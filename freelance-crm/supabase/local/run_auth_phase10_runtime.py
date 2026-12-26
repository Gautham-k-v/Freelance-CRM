#!/usr/bin/env python3
"""Phase 10 local runtime checks. Does not print secrets, tokens, or Google credentials.

Genuine Google OAuth and One-Tap are not claimed by this script. Simulated
Google identity rows are labeled as database fixtures.
"""
from __future__ import annotations

import hashlib
import json
import secrets
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]
PASSWORD = "Phase10Test1"


def env_value(path, key):
    for line in Path(path).read_text().splitlines():
        if line.startswith(key + "="):
            return line.split("=", 1)[1].strip()
    raise SystemExit("missing " + key)


ANON = env_value(APP / ".env.local", "VITE_SUPABASE_ANON_KEY")
SERVICE = env_value(APP / "supabase/functions/.env.local", "SUPABASE_SERVICE_ROLE_KEY")


def psql(sql):
    output = subprocess.check_output(PSQL + ["-qAt", "-c", sql], text=True).strip()
    lines = [line for line in output.splitlines() if line and not line.startswith(("INSERT ", "UPDATE ", "DELETE "))]
    return "\n".join(lines)


def call(method, url, headers, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            raw = resp.read()
            try:
                parsed = json.loads(raw.decode() or "null")
            except Exception:
                parsed = None
            return resp.status, parsed
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        try:
            parsed = json.loads(raw.decode() or "null")
        except Exception:
            parsed = {"raw": raw.decode(errors="replace")[:180]}
        return exc.code, parsed


def anon(token=None):
    return {
        "apikey": ANON,
        "Authorization": f"Bearer {token or ANON}",
        "Content-Type": "application/json",
        "Origin": ORIGIN,
    }


def service():
    return {"apikey": SERVICE, "Authorization": f"Bearer {SERVICE}", "Content-Type": "application/json"}


def register(payload, token=None):
    return call("POST", f"{API}/functions/v1/register-account", anon(token), payload)


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


def secret_hash(secret):
    return hashlib.sha256(secret.encode()).hexdigest()


def insert_intent(role, secret, minutes=15):
    hashed = secret_hash(secret)
    return psql(
        "insert into public.google_registration_intents (role, expires_at, secret_hash) "
        f"values ('{role}', now() + interval '{int(minutes)} minutes', '{hashed}') returning id;"
    )


def session_for(email):
    st, link = call("POST", f"{API}/auth/v1/admin/generate_link", service(), {"type": "magiclink", "email": email})
    hashed = (link or {}).get("hashed_token") or ((link or {}).get("properties") or {}).get("hashed_token")
    if not hashed:
        return ""
    _, verified_body = call("POST", f"{API}/auth/v1/verify", {"apikey": ANON, "Content-Type": "application/json"}, {"type": "magiclink", "token_hash": hashed})
    return (verified_body or {}).get("access_token") or ""


def create_google_fixture(email, stamp, suffix, identity_data):
    call(
        "POST",
        f"{API}/auth/v1/admin/users",
        service(),
        {"email": email, "email_confirm": True, "user_metadata": {"full_name": "Google Fixture"}, "app_metadata": {"crm_provisioned": "google_fixture", "provider": "google", "providers": ["google"]}},
    )
    user_id = psql(f"select id from auth.users where email='{email}';")
    if not user_id:
        return ""
    payload = json.dumps(identity_data).replace("'", "''")
    subprocess.check_call(
        PSQL
        + [
            "-c",
            "insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at) "
            f"values ('phase10-{suffix}-{stamp}', '{user_id}', '{payload}'::jsonb, 'google', now(), now(), now());",
        ]
    )
    subprocess.check_call(PSQL + ["-c", f"update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data,'{{}}'::jsonb) || '{{\"provider\":\"google\",\"providers\":[\"google\"]}}'::jsonb where id='{user_id}';"])
    return user_id


def cleanup(emails):
    if not emails:
        return
    listed = ",".join("'" + email.replace("'", "") + "'" for email in emails)
    ids = psql(f"select coalesce(string_agg(quote_literal(id::text), ','), '') from auth.users where email in ({listed});")
    if ids:
        subprocess.check_call(PSQL + ["-c", f"delete from public.notifications where recipient_user_id in ({ids}) or actor_user_id in ({ids});"])
        subprocess.check_call(PSQL + ["-c", f"delete from public.account_lifecycle_audit where target_user_id in ({ids}) or actor_user_id in ({ids});"])
        subprocess.check_call(PSQL + ["-c", f"delete from public.registration_setup_state where user_id in ({ids});"])
        subprocess.check_call(PSQL + ["-c", f"delete from public.registration_otp_state where user_id in ({ids});"])
        subprocess.check_call(PSQL + ["-c", f"delete from public.employees where user_id in ({ids});"])
        subprocess.check_call(PSQL + ["-c", f"delete from public.employers where user_id in ({ids});"])
        subprocess.check_call(PSQL + ["-c", f"delete from public.clients where user_id in ({ids});"])
        subprocess.check_call(PSQL + ["-c", f"delete from public.profiles where id in ({ids});"])
    subprocess.check_call(PSQL + ["-c", f"delete from auth.users where email in ({listed});"])


def main():
    stamp = str(int(time.time()))
    emails = []
    results = {}
    before_business = psql(
        "select count(*) from public.profiles where email in ('bootcampmaterial9@gmail.com','theplanethack54@gmail.com','codextech2025@gmail.com') and status='active';"
    )
    subprocess.check_call(PSQL + ["-c", "delete from public.registration_rate_limits where bucket = 'google_register';"])
    try:
        run_checks(stamp, emails, results, before_business)
    finally:
        cleanup(emails)
        subprocess.check_call(PSQL + ["-c", "delete from public.google_registration_intents where consumed_at is null and created_at > now() - interval '2 hours';"])
        subprocess.check_call(PSQL + ["-c", "delete from public.invitation_email_claims where email like 'phase10.%@localhost.test';"])
        subprocess.check_call(PSQL + ["-c", "delete from public.invitation_email_claims where email like 'phase10.%@localhost.test';"])


def run_checks(stamp, emails, results, before_business):

    st, settings = call("GET", f"{API}/auth/v1/settings", {"apikey": ANON})
    record(
        results,
        "google_provider_available",
        st == 200 and (settings or {}).get("external", {}).get("google") is True and (settings or {}).get("disable_signup") is False,
        {"status": st, "google": (settings or {}).get("external", {}).get("google"), "disable_signup": (settings or {}).get("disable_signup")},
    )

    native_email = f"phase10.native.{stamp}@localhost.test"
    emails.append(native_email)
    st, body = call("POST", f"{API}/auth/v1/signup", {"apikey": ANON, "Content-Type": "application/json"}, {"email": native_email, "password": PASSWORD})
    native_rows = psql(f"select count(*) from auth.users where email='{native_email}';")
    record(results, "native_email_signup_closed", st in (400, 403, 422, 500) and native_rows == "0", {"status": st, "rows": native_rows})

    unflagged = f"phase10.unflagged.{stamp}@localhost.test"
    emails.append(unflagged)
    st, body = call("POST", f"{API}/auth/v1/admin/users", service(), {"email": unflagged, "password": PASSWORD, "email_confirm": True})
    unflagged_rows = psql(f"select count(*) from auth.users where email='{unflagged}';")
    record(results, "unflagged_admin_create_blocked", st >= 400 and unflagged_rows == "0", {"status": st, "rows": unflagged_rows})

    flagged = f"phase10.flagged.{stamp}@localhost.test"
    emails.append(flagged)
    st, body = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        service(),
        {"email": flagged, "password": PASSWORD, "email_confirm": True, "app_metadata": {"crm_provisioned": "admin_fixture"}},
    )
    flagged_rows = psql(f"select count(*) from auth.users where email='{flagged}';")
    record(results, "flagged_admin_create_allowed", st == 200 and flagged_rows == "1", {"status": st, "rows": flagged_rows})

    invite_email = f"phase10.invite.{stamp}@localhost.test"
    emails.append(invite_email)
    admin_actor = psql("select id from public.profiles where role='admin' and status='active' order by created_at limit 1;")
    if admin_actor:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invitation_email_claims (email, actor_id) values ('{invite_email}', '{admin_actor}') on conflict (email) do update set claimed_at = now(), actor_id = excluded.actor_id;"])
    st, body = call("POST", f"{API}/auth/v1/admin/generate_link", service(), {"type": "invite", "email": invite_email})
    invited = psql(f"select (invited_at is not null)::text from auth.users where email='{invite_email}';")
    record(results, "invite_generate_link_allowed", st == 200 and invited == "true", {"status": st, "invited": invited})

    p9_email = f"phase10.p9.{stamp}@localhost.test"
    emails.append(p9_email)
    st, body = register({"action": "register", "role": "developer", "fullName": "Phase10 Compat", "email": p9_email})
    p9_profile = psql(f"select coalesce(role,'')||'|'||status||'|'||coalesce(account_origin,'') from public.profiles where email='{p9_email}';")
    record(results, "phase9_email_registration_preserved", st == 200 and (body or {}).get("needsVerification") is True and p9_profile == "developer|pending_verification|public", {"status": st, "profile": p9_profile})

    st, body = register({"action": "register", "role": "admin", "fullName": "Nope", "email": f"phase10.admin.{stamp}@localhost.test"})
    record(results, "public_admin_registration_denied", st == 400, {"status": st})
    st, body = register({"action": "register", "role": "client", "fullName": "Nope", "email": f"phase10.client.{stamp}@localhost.test"})
    record(results, "public_client_registration_denied", st == 400, {"status": st})

    st, body = register({"action": "start_google_registration", "role": "developer"})
    developer_intent = (body or {}).get("intentId")
    developer_secret = (body or {}).get("intentSecret") or ""
    record(
        results,
        "google_intent_developer",
        st == 200 and bool(developer_intent) and len(developer_secret) == 64,
        {"status": st, "has_intent": bool(developer_intent), "has_proof": len(developer_secret) == 64},
    )
    st, body = register({"action": "start_google_registration", "role": "employer"})
    record(results, "google_intent_employer", st == 200 and bool((body or {}).get("intentId")) and len((body or {}).get("intentSecret") or "") == 64, {"status": st})
    st, body = register({"action": "start_google_registration", "role": "admin"})
    record(results, "google_intent_admin_denied", st == 400, {"status": st})
    st, body = register({"action": "start_google_registration", "role": "client"})
    record(results, "google_intent_client_denied", st == 400, {"status": st})
    st, body = register({"action": "complete_google_registration", "role": "developer", "intentId": developer_intent, "intentSecret": developer_secret})
    record(results, "google_complete_requires_session", st == 401, {"status": st})

    google_email = f"phase10.google.{stamp}@localhost.test"
    emails.append(google_email)
    st, created = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        service(),
        {"email": google_email, "email_confirm": True, "user_metadata": {"full_name": "Google Fixture"}, "app_metadata": {"crm_provisioned": "google_fixture", "provider": "google", "providers": ["google"]}},
    )
    google_id = psql(f"select id from auth.users where email='{google_email}';")
    if google_id:
        subprocess.check_call(
            PSQL
            + [
                "-c",
                "insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at) "
                f"values ('phase10-google-{stamp}', '{google_id}', "
                f"'{{\"sub\":\"phase10-google-{stamp}\",\"email\":\"{google_email}\",\"email_verified\":true}}'::jsonb, "
                "'google', now(), now(), now());",
            ]
        )
        subprocess.check_call(PSQL + ["-c", f"update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data,'{{}}'::jsonb) || '{{\"provider\":\"google\",\"providers\":[\"google\"]}}'::jsonb where id='{google_id}';"])
    verified = psql(f"select public.google_identity_is_verified('{google_id}')::text;") if google_id else "false"
    record(results, "simulated_google_identity_verified", st == 200 and verified == "true", {"create": st, "verified": verified, "kind": "database_fixture"})

    if google_id and developer_intent:
        st, link = call("POST", f"{API}/auth/v1/admin/generate_link", service(), {"type": "magiclink", "email": google_email})
        hashed = (link or {}).get("hashed_token") or ((link or {}).get("properties") or {}).get("hashed_token")
        token = ""
        if hashed:
            vst, verified_body = call("POST", f"{API}/auth/v1/verify", {"apikey": ANON, "Content-Type": "application/json"}, {"type": "magiclink", "token_hash": hashed})
            token = (verified_body or {}).get("access_token") or ""
        missing_st, _ = register({"action": "complete_google_registration", "role": "developer", "intentId": developer_intent, "fullName": "Google Fixture"}, token or None)
        record(results, "google_complete_requires_transaction_proof", missing_st == 400, {"status": missing_st, "kind": "database_fixture"})
        stolen_st, _ = register({"action": "complete_google_registration", "role": "developer", "intentId": developer_intent, "intentSecret": secrets.token_hex(32), "fullName": "Google Fixture"}, token or None)
        record(results, "google_complete_rejects_wrong_transaction_proof", stolen_st == 400, {"status": stolen_st, "kind": "database_fixture"})
        st, body = register({"action": "complete_google_registration", "role": "developer", "intentId": developer_intent, "intentSecret": developer_secret, "fullName": "Google Fixture"}, token or None)
        profile = psql(f"select coalesce(role,'')||'|'||status||'|'||coalesce(account_origin,'') from public.profiles where id='{google_id}';")
        ready = psql(f"select public.profile_google_credential_is_ready('{google_id}')::text;")
        password_ready = psql(f"select public.profile_password_is_ready('{google_id}')::text;")
        record(
            results,
            "simulated_google_registration_pending_approval",
            st == 200 and profile == "developer|pending_approval|public" and ready == "true" and password_ready == "false",
            {"status": st, "profile": profile, "google_ready": ready, "password_ready": password_ready, "kind": "database_fixture"},
        )

        admin_email = f"phase10.approver.{stamp}@localhost.test"
        emails.append(admin_email)
        call("POST", f"{API}/auth/v1/admin/users", service(), {"email": admin_email, "password": PASSWORD, "email_confirm": True, "app_metadata": {"crm_provisioned": "admin_fixture"}})
        admin_id = psql(f"select id from public.profiles where email='{admin_email}';")
        if admin_id:
            subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{admin_id}') on conflict (user_id) do nothing;"])
            subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='admin', status='active' where id='{admin_id}';"])
        ast, admin_session = call("POST", f"{API}/auth/v1/token?grant_type=password", {"apikey": ANON, "Content-Type": "application/json"}, {"email": admin_email, "password": PASSWORD})
        admin_token = (admin_session or {}).get("access_token")
        if admin_token:
            pst, pbody = call(
                "POST",
                f"{API}/rest/v1/rpc/admin_apply_account_status",
                {**anon(admin_token), "Prefer": "return=representation"},
                {
                    "p_user_id": google_id,
                    "p_expected_status": "pending_approval",
                    "p_new_status": "active",
                },
            )
            after = psql(f"select status from public.profiles where id='{google_id}';")
            record(
                results,
                "google_ready_account_can_be_approved",
                pst == 200 and (pbody or {}).get("ok") is True and after == "active",
                {"status": pst, "profile": after, "kind": "database_fixture"},
            )
        else:
            record(results, "google_ready_account_can_be_approved", False, {"admin_signin": ast})

        # Direct REST cannot write google_ready_at.
        if token:
            rst, _ = call(
                "PATCH",
                f"{API}/rest/v1/registration_setup_state?user_id=eq.{google_id}",
                {**anon(token), "Prefer": "return=representation"},
                {"google_ready_at": "2026-01-01T00:00:00Z"},
            )
            record(results, "direct_google_ready_write_denied", rst in (401, 403, 404, 405), {"status": rst})

    # Password-only public pending_approval still cannot activate without password readiness.
    pending_email = f"phase10.pendingpw.{stamp}@localhost.test"
    emails.append(pending_email)
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": pending_email, "password": PASSWORD, "email_confirm": True, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    pending_id = psql(f"select id from public.profiles where email='{pending_email}';")
    if pending_id:
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='pending_approval', account_origin='public' where id='{pending_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{pending_id}', 'EMP-{pending_id[:8].upper()}') on conflict do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.registration_setup_state (user_id, email_verified_at) values ('{pending_id}', now()) on conflict (user_id) do update set email_verified_at = excluded.email_verified_at, password_ready_at = null, google_ready_at = null;"])
    admin_email = f"phase10.approver.{stamp}@localhost.test"
    ast, admin_session = call("POST", f"{API}/auth/v1/token?grant_type=password", {"apikey": ANON, "Content-Type": "application/json"}, {"email": admin_email, "password": PASSWORD})
    admin_token = (admin_session or {}).get("access_token")
    if pending_id and admin_token:
        pst, body = call(
            "PATCH",
            f"{API}/rest/v1/profiles?id=eq.{pending_id}",
            {**anon(admin_token), "Prefer": "return=representation"},
            {"status": "active"},
        )
        after = psql(f"select status from public.profiles where id='{pending_id}';")
        record(results, "password_account_still_needs_password_readiness", after == "pending_approval" and pst >= 400, {"status": pst, "profile": after})

    # Cross-role: existing developer Google fixture cannot complete employer intent.
    # Insert the follow-up intent directly so the local HTTP rate limit does not hide the role check.
    employer_secret = secrets.token_hex(32)
    employer_intent = insert_intent("employer", employer_secret)
    if google_id and employer_intent:
        st, link = call("POST", f"{API}/auth/v1/admin/generate_link", service(), {"type": "magiclink", "email": google_email})
        hashed = (link or {}).get("hashed_token") or ((link or {}).get("properties") or {}).get("hashed_token")
        token = ""
        if hashed:
            _, verified_body = call("POST", f"{API}/auth/v1/verify", {"apikey": ANON, "Content-Type": "application/json"}, {"type": "magiclink", "token_hash": hashed})
            token = (verified_body or {}).get("access_token") or ""
        cst, cbody = register({"action": "complete_google_registration", "role": "employer", "intentId": employer_intent, "intentSecret": employer_secret}, token or None)
        role_now = psql(f"select role from public.profiles where id='{google_id}';")
        record(results, "cross_role_google_registration_denied", cst == 409 and role_now == "developer", {"status": cst, "role": role_now, "kind": "database_fixture"})

    # Existing admin cannot be claimed.
    admin_claim_email = f"phase10.adminclaim.{stamp}@localhost.test"
    emails.append(admin_claim_email)
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": admin_claim_email, "email_confirm": True, "app_metadata": {"crm_provisioned": "admin_fixture", "provider": "google"}})
    admin_claim_id = psql(f"select id from auth.users where email='{admin_claim_email}';")
    if admin_claim_id:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{admin_claim_id}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='admin', status='active' where id='{admin_claim_id}';"])
        subprocess.check_call(
            PSQL
            + [
                "-c",
                "insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at) "
                f"values ('phase10-admin-{stamp}', '{admin_claim_id}', "
                f"'{{\"sub\":\"phase10-admin-{stamp}\",\"email\":\"{admin_claim_email}\",\"email_verified\":true}}'::jsonb, "
                "'google', now(), now(), now());",
            ]
        )
        admin_secret = secrets.token_hex(32)
        intent_id = insert_intent("developer", admin_secret)
        st, link = call("POST", f"{API}/auth/v1/admin/generate_link", service(), {"type": "magiclink", "email": admin_claim_email})
        hashed = (link or {}).get("hashed_token") or ((link or {}).get("properties") or {}).get("hashed_token")
        token = ""
        if hashed:
            _, verified_body = call("POST", f"{API}/auth/v1/verify", {"apikey": ANON, "Content-Type": "application/json"}, {"type": "magiclink", "token_hash": hashed})
            token = (verified_body or {}).get("access_token") or ""
        cst, cbody = register({"action": "complete_google_registration", "role": "developer", "intentId": intent_id, "intentSecret": admin_secret}, token or None)
        role_now = psql(f"select role||'|'||status from public.profiles where id='{admin_claim_id}';")
        record(results, "admin_google_claim_denied", cst == 403 and role_now == "admin|active", {"status": cst, "profile": role_now, "kind": "database_fixture"})

    unverified_email = f"phase10.unverified.{stamp}@localhost.test"
    emails.append(unverified_email)
    unverified_id = create_google_fixture(
        unverified_email,
        stamp,
        "unverified",
        {"sub": f"phase10-unverified-{stamp}", "email": unverified_email, "email_verified": False},
    )
    unverified_claim = psql(f"select public.google_identity_is_verified('{unverified_id}')::text;") if unverified_id else "true"
    unverified_secret = secrets.token_hex(32)
    unverified_intent = insert_intent("developer", unverified_secret)
    unverified_token = session_for(unverified_email) if unverified_id else ""
    unverified_st, _ = register({"action": "complete_google_registration", "role": "developer", "intentId": unverified_intent, "intentSecret": unverified_secret}, unverified_token or None)
    unverified_profile = psql(f"select coalesce(role,'')||'|'||status from public.profiles where id='{unverified_id}';") if unverified_id else ""
    record(
        results,
        "false_google_email_verified_rejected",
        unverified_claim == "false" and unverified_st == 403 and unverified_profile.startswith("|"),
        {"verified": unverified_claim, "status": unverified_st, "profile": unverified_profile, "kind": "database_fixture"},
    )

    missing_claim_email = f"phase10.missingclaim.{stamp}@localhost.test"
    emails.append(missing_claim_email)
    missing_claim_id = create_google_fixture(
        missing_claim_email,
        stamp,
        "missingclaim",
        {"sub": f"phase10-missingclaim-{stamp}", "email": missing_claim_email},
    )
    missing_claim_verified = psql(f"select public.google_identity_is_verified('{missing_claim_id}')::text;") if missing_claim_id else "true"
    missing_claim_secret = secrets.token_hex(32)
    missing_claim_intent = insert_intent("employer", missing_claim_secret)
    missing_claim_token = session_for(missing_claim_email) if missing_claim_id else ""
    missing_claim_st, _ = register({"action": "complete_google_registration", "role": "employer", "intentId": missing_claim_intent, "intentSecret": missing_claim_secret}, missing_claim_token or None)
    record(
        results,
        "missing_google_email_verified_rejected",
        missing_claim_verified == "false" and missing_claim_st == 403,
        {"verified": missing_claim_verified, "status": missing_claim_st, "kind": "database_fixture"},
    )

    for role, status_name, satellite_sql in (
        ("developer", "rejected", "insert into public.employees (user_id, employee_code) values ('{user_id}', 'EMP-{code}') on conflict (user_id) do nothing;"),
        ("developer", "inactive", "insert into public.employees (user_id, employee_code) values ('{user_id}', 'EMP-{code}') on conflict (user_id) do nothing;"),
        ("employer", "rejected", "insert into public.employers (user_id, company_name) values ('{user_id}', 'Phase10 Co') on conflict (user_id) do nothing;"),
        ("employer", "inactive", "insert into public.employers (user_id, company_name) values ('{user_id}', 'Phase10 Co') on conflict (user_id) do nothing;"),
    ):
        life_email = f"phase10.{role}.{status_name}.{stamp}@localhost.test"
        emails.append(life_email)
        life_id = create_google_fixture(
            life_email,
            stamp,
            f"{role}-{status_name}",
            {"sub": f"phase10-{role}-{status_name}-{stamp}", "email": life_email, "email_verified": True},
        )
        if life_id:
            subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='{role}', status='{status_name}', account_origin='public' where id='{life_id}';"])
            subprocess.check_call(PSQL + ["-c", satellite_sql.format(user_id=life_id, code=life_id[:8].upper())])
        life_secret = secrets.token_hex(32)
        life_intent = insert_intent(role, life_secret)
        life_token = session_for(life_email) if life_id else ""
        life_st, _ = register({"action": "complete_google_registration", "role": role, "intentId": life_intent, "intentSecret": life_secret}, life_token or None)
        life_after = psql(f"select role||'|'||status||'|'||account_origin from public.profiles where id='{life_id}';") if life_id else ""
        record(
            results,
            f"{status_name}_{role}_google_registration_refused",
            life_st == 403 and life_after == f"{role}|{status_name}|public",
            {"status": life_st, "profile": life_after, "kind": "database_fixture"},
        )

    if google_id and developer_intent and developer_secret:
        replay_token = session_for(google_email)
        replay_st, replay_body = register({"action": "complete_google_registration", "role": "developer", "intentId": developer_intent, "intentSecret": developer_secret}, replay_token or None)
        replay_profile = psql(f"select role||'|'||status from public.profiles where id='{google_id}';")
        record(
            results,
            "same_user_google_registration_replay_is_idempotent",
            replay_st == 200 and (replay_body or {}).get("alreadyComplete") is True and replay_profile == "developer|active",
            {"status": replay_st, "profile": replay_profile, "kind": "database_fixture"},
        )

    expired_email = f"phase10.expired.{stamp}@localhost.test"
    emails.append(expired_email)
    expired_id = create_google_fixture(
        expired_email,
        stamp,
        "expired",
        {"sub": f"phase10-expired-{stamp}", "email": expired_email, "email_verified": True},
    )
    expired_secret = secrets.token_hex(32)
    expired_intent = insert_intent("developer", expired_secret, minutes=15)
    if expired_intent:
        subprocess.check_call(PSQL + ["-c", f"update public.google_registration_intents set expires_at = now() - interval '1 minute' where id='{expired_intent}';"])
    expired_token = session_for(expired_email) if expired_id else ""
    expired_st, _ = register({"action": "complete_google_registration", "role": "developer", "intentId": expired_intent, "intentSecret": expired_secret}, expired_token or None)
    expired_profile = psql(f"select coalesce(role,'') from public.profiles where id='{expired_id}';") if expired_id else "set"
    record(results, "expired_google_intent_rejected", expired_st == 400 and expired_profile == "", {"status": expired_st, "role": expired_profile, "kind": "database_fixture"})

    subprocess.check_call(PSQL + ["-c", "update public.google_registration_intents set expires_at = now() - interval '1 minute' where consumed_at is null;"])
    hook_native = psql("select public.hook_guard_auth_user_created('{\"user\":{\"app_metadata\":{\"provider\":\"email\"}}}'::jsonb) -> 'error' ->> 'message';")
    hook_google_closed = psql("select public.hook_guard_auth_user_created('{\"user\":{\"app_metadata\":{\"provider\":\"google\"}}}'::jsonb) -> 'error' ->> 'message';")
    open_secret = secrets.token_hex(32)
    insert_intent("developer", open_secret)
    hook_google_open = psql("select public.hook_guard_auth_user_created('{\"user\":{\"app_metadata\":{\"provider\":\"google\"}}}'::jsonb) -> 'error' ->> 'message';")
    hook_invite_email = f"phase10.hookinvite.{stamp}@localhost.test"
    if admin_actor:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invitation_email_claims (email, actor_id) values ('{hook_invite_email}', '{admin_actor}') on conflict (email) do update set claimed_at = now(), actor_id = excluded.actor_id;"])
    hook_invite = psql(f"select public.hook_guard_auth_user_created('{{\"user\":{{\"email\":\"{hook_invite_email}\",\"app_metadata\":{{\"provider\":\"email\"}}}}}}'::jsonb)::text;")
    hook_provisioned = psql("select public.hook_guard_auth_user_created('{\"user\":{\"app_metadata\":{\"provider\":\"email\",\"crm_provisioned\":\"public_registration\"}}}'::jsonb)::text;")
    record(
        results,
        "before_user_created_hook_policy",
        hook_native == "Native email registration is closed."
        and hook_google_closed == "Google account creation requires a trusted registration request."
        and hook_google_open == "Google account creation requires a trusted registration request."
        and hook_invite == "{}"
        and hook_provisioned == "{}",
        {"native": hook_native, "google_closed": hook_google_closed, "google_open": hook_google_open, "invite": hook_invite, "provisioned": hook_provisioned},
    )

    unknown_otp_email = f"phase10.unknownotp.{stamp}@localhost.test"
    unknown_st, unknown_body = call("POST", f"{API}/auth/v1/otp", {"apikey": ANON, "Content-Type": "application/json"}, {"email": unknown_otp_email})
    unknown_rows = psql(f"select count(*) from auth.users where email='{unknown_otp_email}';")
    record(results, "unknown_otp_cannot_create_user", unknown_rows == "0" and unknown_st >= 400, {"status": unknown_st, "rows": unknown_rows})

    invalid_st, invalid_body = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=id_token",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"provider": "google", "id_token": "invalid.token.value", "nonce": "abc"},
    )
    record(results, "invalid_google_id_token_rejected", invalid_st == 400, {"status": invalid_st})

    after_business = psql(
        "select count(*) from public.profiles where email in ('bootcampmaterial9@gmail.com','theplanethack54@gmail.com','codextech2025@gmail.com') and status='active';"
    )
    record(results, "business_accounts_preserved", before_business == "3" and after_business == "3", {"before": before_business, "after": after_business})

    cleanup(emails)
    leftover = psql("select count(*) from auth.users where email like 'phase10.%@localhost.test';")
    record(results, "phase10_fixtures_removed", leftover == "0", {"leftover": leftover})

    passed = sum(1 for item in results.values() if item["ok"])
    print(json.dumps({"passed": passed, "total": len(results), "failed": [name for name, item in results.items() if not item["ok"]], "results": results}))
    if passed != len(results):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
