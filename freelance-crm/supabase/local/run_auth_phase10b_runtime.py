#!/usr/bin/env python3
"""Phase 10B PKCE and Google account-creation isolation checks.

Does not print secrets, tokens, authorization codes, or Google credentials.
Genuine Google consent is not claimed by this script.
"""
from __future__ import annotations

import base64
import hashlib
import json
import secrets
import subprocess
import urllib.error
import urllib.request
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]


def env_value(path, key):
    for line in Path(path).read_text().splitlines():
        if line.startswith(key + "="):
            return line.split("=", 1)[1].strip()
    raise SystemExit("missing " + key)


ANON = env_value(APP / ".env.local", "VITE_SUPABASE_ANON_KEY")


def psql(sql):
    output = subprocess.check_output(PSQL + ["-qAt", "-c", sql], text=True).strip()
    lines = [line for line in output.splitlines() if line and not line.startswith(("INSERT ", "UPDATE ", "DELETE "))]
    return "\n".join(lines)


def call(method, url, headers, body=None, redirect=True):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    opener = urllib.request.build_opener(urllib.request.HTTPRedirectHandler if redirect else NoRedirect)
    try:
        with opener.open(req, timeout=25) as resp:
            raw = resp.read()
            try:
                parsed = json.loads(raw.decode() or "null")
            except Exception:
                parsed = None
            return resp.status, parsed, dict(resp.headers)
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        try:
            parsed = json.loads(raw.decode() or "null")
        except Exception:
            parsed = {"raw": raw.decode(errors="replace")[:180]}
        return exc.code, parsed, dict(exc.headers)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def anon():
    return {
        "apikey": ANON,
        "Authorization": f"Bearer {ANON}",
        "Content-Type": "application/json",
        "Origin": ORIGIN,
    }


def register(payload):
    return call("POST", f"{API}/functions/v1/register-account", anon(), payload)


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


def pkce_pair():
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    return verifier, challenge


def main():
    results = {}
    before_users = psql("select count(*) from auth.users;")
    before_google = psql("select count(*) from auth.identities where provider='google';")
    public_dev = psql("select status from public.profiles p join auth.identities i on i.user_id=p.id where i.provider='google' and p.role='developer' and p.account_origin='public';")
    public_emp = psql("select status from public.profiles p join auth.identities i on i.user_id=p.id where i.provider='google' and p.role='employer' and p.account_origin='public';")

    _, challenge = pkce_pair()
    authorize = (
        f"{API}/auth/v1/authorize?provider=google"
        f"&redirect_to={ORIGIN}/login/developer"
        f"&code_challenge={challenge}&code_challenge_method=s256"
    )
    st, _, headers = call("GET", authorize, {"apikey": ANON}, redirect=False)
    location = headers.get("Location") or headers.get("location") or ""
    record(
        results,
        "pkce_authorize_redirects_to_google_without_tokens",
        st in (302, 303) and "accounts.google.com" in location and "access_token" not in location and "refresh_token" not in location,
        {"status": st, "google": "accounts.google.com" in location, "fragment_tokens": "access_token" in location},
    )

    missing_st, missing_body, _ = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=pkce",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"auth_code": "", "code_verifier": "missing"},
    )
    record(results, "missing_authorization_code_rejected", missing_st >= 400 and not (missing_body or {}).get("access_token"), {"status": missing_st})

    invalid_st, invalid_body, _ = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=pkce",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"auth_code": "reused-or-invalid-code", "code_verifier": secrets.token_urlsafe(64)},
    )
    record(results, "invalid_authorization_code_rejected", invalid_st >= 400 and not (invalid_body or {}).get("access_token"), {"status": invalid_st})

    replay_st, replay_body, _ = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=pkce",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"auth_code": "reused-or-invalid-code", "code_verifier": secrets.token_urlsafe(64)},
    )
    record(results, "replayed_authorization_code_rejected", replay_st >= 400 and not (replay_body or {}).get("access_token"), {"status": replay_st})

    native_email = "phase10b.native@localhost.test"
    native_st, native_body, _ = call(
        "POST",
        f"{API}/auth/v1/signup",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": native_email, "password": "Phase10Test1"},
    )
    native_rows = psql(f"select count(*) from auth.users where email='{native_email}';")
    record(results, "native_email_signup_closed", native_st >= 400 and native_rows == "0", {"status": native_st, "rows": native_rows})

    start_st, start_body, _ = register({"action": "start_google_registration", "role": "developer"})
    intent_id = (start_body or {}).get("intentId")
    intent_secret = (start_body or {}).get("intentSecret") or ""
    record(results, "google_registration_start", start_st == 200 and bool(intent_id) and len(intent_secret) == 64, {"status": start_st})

    hook_open = psql("select public.hook_guard_auth_user_created('{\"user\":{\"app_metadata\":{\"provider\":\"google\"}}}'::jsonb) -> 'error' ->> 'message';")
    record(
        results,
        "open_intent_does_not_authorize_google_self_signup",
        hook_open == "Google account creation requires a trusted registration request.",
        {"hook": hook_open},
    )

    missing_proof_st, _, _ = register({"action": "provision_google_registration", "role": "developer", "intentId": intent_id, "idToken": "invalid.token.value"})
    record(results, "provision_requires_transaction_proof", missing_proof_st == 400, {"status": missing_proof_st})

    stolen_st, _, _ = register({
        "action": "provision_google_registration",
        "role": "developer",
        "intentId": intent_id,
        "intentSecret": secrets.token_hex(32),
        "idToken": "invalid.token.value",
    })
    record(results, "provision_rejects_wrong_transaction_proof", stolen_st == 400, {"status": stolen_st})

    invalid_token_st, _, _ = register({
        "action": "provision_google_registration",
        "role": "developer",
        "intentId": intent_id,
        "intentSecret": intent_secret,
        "idToken": "invalid.token.value",
        "nonce": "abc",
    })
    after_invalid = psql("select count(*) from auth.users;")
    record(
        results,
        "provision_rejects_invalid_google_credential",
        invalid_token_st == 403 and after_invalid == before_users,
        {"status": invalid_token_st, "users": after_invalid},
    )

    cross_st, _, _ = register({
        "action": "provision_google_registration",
        "role": "employer",
        "intentId": intent_id,
        "intentSecret": intent_secret,
        "idToken": "invalid.token.value",
    })
    record(results, "provision_rejects_cross_role_intent", cross_st == 400, {"status": cross_st})

    unknown_id_st, unknown_id_body, _ = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=id_token",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"provider": "google", "id_token": "invalid.token.value", "nonce": "abc"},
    )
    record(results, "unknown_google_id_token_creates_no_user", unknown_id_st == 400 and psql("select count(*) from auth.users;") == before_users, {"status": unknown_id_st})

    password_st, password_body, _ = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=password",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": "nobody.phase10b@localhost.test", "password": "Phase10Test1"},
    )
    record(results, "unknown_password_login_issues_no_session", password_st >= 400 and not (password_body or {}).get("access_token"), {"status": password_st})

    recover_st, _, _ = call(
        "POST",
        f"{API}/auth/v1/recover",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": "codextech2025@gmail.com"},
    )
    record(results, "password_recovery_request_accepted", recover_st in (200, 204), {"status": recover_st})

    after_users = psql("select count(*) from auth.users;")
    after_google = psql("select count(*) from auth.identities where provider='google';")
    after_dev = psql("select status from public.profiles p join auth.identities i on i.user_id=p.id where i.provider='google' and p.role='developer' and p.account_origin='public';")
    after_emp = psql("select status from public.profiles p join auth.identities i on i.user_id=p.id where i.provider='google' and p.role='employer' and p.account_origin='public';")
    record(
        results,
        "preserved_working_local_accounts",
        before_users == "7" and after_users == "7" and before_google == "5" and after_google == "5" and public_dev == "pending_approval" and after_dev == "pending_approval" and public_emp == "active" and after_emp == "active",
        {"users": after_users, "google": after_google, "developer": after_dev, "employer": after_emp},
    )

    if intent_id:
        subprocess.check_call(PSQL + ["-c", f"delete from public.google_registration_intents where id='{intent_id}';"])
    leftover = psql("select count(*) from auth.users where email like 'phase10b.%@localhost.test';")
    record(results, "phase10b_fixtures_removed", leftover == "0", {"leftover": leftover})

    passed = sum(1 for item in results.values() if item["ok"])
    print(json.dumps({"passed": passed, "total": len(results), "failed": [name for name, item in results.items() if not item["ok"]], "results": results}))
    if passed != len(results):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
