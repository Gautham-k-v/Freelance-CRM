#!/usr/bin/env python3
"""Phase 9 invitation, recovery, password-change, and remaining REST checks.

Uses dedicated fixtures only. Does not print secrets, tokens, OTPs, or mail links.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

EVID = Path("/Users/gautham/FreelanceCRM-working-local-rehearsals/auth_p9_20261225T090000Z")
APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
MAILPIT = "http://127.0.0.1:54324"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]
PASSWORD = "Phase9Test1"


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
    return {"apikey": ANON, "Authorization": f"Bearer {token or ANON}", "Content-Type": "application/json", "Origin": ORIGIN}


def service():
    return {"apikey": SERVICE, "Authorization": f"Bearer {SERVICE}", "Content-Type": "application/json"}


def grant(email, password):
    return call("POST", f"{API}/auth/v1/token?grant_type=password", {"apikey": ANON, "Content-Type": "application/json"}, {"email": email, "password": password})


def latest_mail(email):
    _, listing = call("GET", f"{MAILPIT}/api/v1/messages", {})
    for item in (listing or {}).get("messages") or []:
        recipients = [(entry.get("Address") or "").lower() for entry in (item.get("To") or []) if isinstance(entry, dict)]
        if email.lower() not in recipients:
            continue
        _, detail = call("GET", f"{MAILPIT}/api/v1/message/{item.get('ID')}", {})
        return detail or {}
    return {}


def record(results, name, ok, detail=None):
    results[name] = {"ok": bool(ok), "detail": detail}


def main():
    results = {}
    stamp = str(int(time.time()))

    # Remaining REST tables for a pending_approval public account from the runtime matrix.
    pending_email = f"phase9.pendingrest.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": pending_email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": "Pending Rest"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    pending_id = psql(f"select id from public.profiles where email='{pending_email}';")
    if pending_id:
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='pending_approval', account_origin='public' where id='{pending_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{pending_id}', 'EMP-{pending_id[:8].upper()}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.registration_setup_state (user_id, email_verified_at, password_ready_at) values ('{pending_id}', now(), now()) on conflict (user_id) do update set email_verified_at = excluded.email_verified_at, password_ready_at = excluded.password_ready_at;"])
    status, body = grant(pending_email, PASSWORD)
    token = (body or {}).get("access_token")
    rest_checks = {}
    if token:
        for table in ["notifications", "project_messages", "project_message_reads", "documents"]:
            exists = psql(f"select to_regclass('public.{table}') is not null;")
            if exists != "t":
                rest_checks[table] = {"present": False}
                continue
            st, rows = call("GET", f"{API}/rest/v1/{table}?select=id&limit=5", anon(token))
            readable = len(rows) if isinstance(rows, list) else 0
            rest_checks[table] = {"status": st, "rows": readable if isinstance(rows, list) else None, "denied": (not isinstance(rows, list)) or readable == 0}
        record(results, "pending_extra_rest", all((item.get("present") is False) or item.get("denied") is True for item in rest_checks.values()), rest_checks)
    else:
        record(results, "pending_extra_rest", False, {"signin": status, "session": False})

    # Invitation acceptance regression with a dedicated invited developer.
    invite_email = f"phase9.inviteaccept.{stamp}@localhost.test"
    st, created = call("POST", f"{API}/auth/v1/admin/users", service(), {"email": invite_email, "email_confirm": False, "user_metadata": {"full_name": "Invite Accept"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    invite_id = (created or {}).get("id")
    if invite_id:
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='pending_approval', full_name='Invite Accept' where id='{invite_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{invite_id}', 'EMP-{invite_id[:8].upper()}');"])
    st, link = call("POST", f"{API}/auth/v1/admin/generate_link", service(), {"type": "invite", "email": invite_email})
    hashed = (link or {}).get("hashed_token") or ((link or {}).get("properties") or {}).get("hashed_token")
    st, verified = call("POST", f"{API}/auth/v1/verify", {"apikey": ANON, "Content-Type": "application/json"}, {"type": "invite", "token_hash": hashed})
    invite_token = (verified or {}).get("access_token")
    if invite_token:
        call("PUT", f"{API}/auth/v1/user", anon(invite_token), {"password": PASSWORD})
        st, activated = call("POST", f"{API}/rest/v1/rpc/activate_invited_account", anon(invite_token), {})
        after = psql(f"select status from public.profiles where email='{invite_email}';")
        record(results, "invitation_acceptance", after == "active", {"activate_status": st, "profile": after})
    else:
        record(results, "invitation_acceptance", False, {"verify": st, "keys": list((verified or {}).keys())[:6]})

    # Password recovery for a dedicated confirmed user.
    recover_email = f"phase9.recover.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": recover_email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": "Recover"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    recover_id = psql(f"select id from public.profiles where email='{recover_email}';")
    if recover_id:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{recover_id}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='active' where id='{recover_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{recover_id}', 'EMP-{recover_id[:8].upper()}');"])
    st, _ = call("POST", f"{API}/auth/v1/recover", {"apikey": ANON, "Content-Type": "application/json"}, {"email": recover_email})
    mail = latest_mail(recover_email)
    text = (mail.get("Text") or "") + " " + (mail.get("HTML") or "")
    record(results, "password_recovery_mail", st in (200, 204) and bool(mail), {"recover_status": st, "mail": bool(mail), "has_localhost": "127.0.0.1" in text or "localhost" in text})

    # Signed-in password change on a dedicated active account.
    change_email = f"phase9.pwchange.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": change_email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": "Change"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    change_id = psql(f"select id from public.profiles where email='{change_email}';")
    if change_id:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{change_id}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='active' where id='{change_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{change_id}', 'EMP-{change_id[:8].upper()}');"])
    st, session = grant(change_email, PASSWORD)
    change_token = (session or {}).get("access_token")
    new_password = "Phase9Test2"
    if change_token:
        st, _ = call("PUT", f"{API}/auth/v1/user", anon(change_token), {"password": new_password})
        old_st, _ = grant(change_email, PASSWORD)
        new_st, _ = grant(change_email, new_password)
        record(results, "signed_in_password_change", st == 200 and old_st == 400 and new_st == 200, {"update": st, "old": old_st, "new": new_st})
        # restore dedicated password so cleanup is consistent
        st2, session2 = grant(change_email, new_password)
        if (session2 or {}).get("access_token"):
            call("PUT", f"{API}/auth/v1/user", anon(session2["access_token"]), {"password": PASSWORD})
    else:
        record(results, "signed_in_password_change", False, {"signin": st})

    # Dedicated role login matrix.
    employer_email = f"phase9.rolelogin.emp.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": employer_email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": "Role Employer"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    employer_id = psql(f"select id from public.profiles where email='{employer_email}';")
    if employer_id:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{employer_id}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='employer', status='active' where id='{employer_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employers (user_id, company_name) values ('{employer_id}', 'Role Co') on conflict (user_id) do nothing;"])
    matrix = {}
    for role, home_email in [
        ("developer", change_email),
        ("employer", employer_email),
    ]:
        st, body = grant(home_email, PASSWORD)
        role_now = psql(f"select role||'|'||status from public.profiles where email='{home_email}';")
        matrix[role] = {"signin": st, "profile": role_now}
    record(results, "dedicated_role_login", matrix["developer"]["signin"] == 200 and matrix["employer"]["signin"] == 200, matrix)

    # Rate-limit response: six registrations for one unused email still collide after the first, but the limiter is per actor+email.
    limit_email = f"phase9.limit.{stamp}@localhost.test"
    statuses = []
    for _ in range(6):
        st, body = call("POST", f"{API}/functions/v1/register-account", anon(), {"action": "register", "role": "developer", "fullName": "Limit", "email": limit_email})
        statuses.append(st)
    record(results, "registration_rate_or_duplicate", 429 in statuses or statuses.count(409) >= 4, {"statuses": statuses})

    # Confirmed users still receive GoTrue magic-link handling. Unconfirmed
    # public registrations stay closed, and native /otp may clear the temporary
    # GoTrue hash because no registrant password is stored yet.
    st, body = call("POST", f"{API}/auth/v1/otp", {"apikey": ANON, "Content-Type": "application/json"}, {"email": change_email})
    pending_otp_email = f"phase9.otpending.{stamp}@localhost.test"
    call("POST", f"{API}/functions/v1/register-account", anon(), {"action": "register", "role": "developer", "fullName": "OTP Pending", "email": pending_otp_email})
    pending_hash_before = psql(f"select (encrypted_password is not null and encrypted_password <> '')::text from auth.users where email='{pending_otp_email}';")
    pending_st, pending_body = call("POST", f"{API}/auth/v1/otp", {"apikey": ANON, "Content-Type": "application/json"}, {"email": pending_otp_email})
    pending_hash_after = psql(f"select (encrypted_password is not null and encrypted_password <> '')::text from auth.users where email='{pending_otp_email}';")
    pending_status = psql(f"select status from public.profiles where email='{pending_otp_email}';")
    pending_session = bool((pending_body or {}).get("access_token") or ((pending_body or {}).get("session") or {}).get("access_token"))
    pending_grant_st, pending_grant = grant(pending_otp_email, PASSWORD)
    record(
        results,
        "native_otp_confirmed_and_pending",
        st == 200
        and pending_st in (200, 422)
        and not pending_session
        and pending_status == "pending_verification"
        and pending_grant_st == 400
        and not (pending_grant or {}).get("access_token"),
        {"confirmed_status": st, "pending_status": pending_st, "pending_code": (pending_body or {}).get("error_code"), "pending_hash_before": pending_hash_before, "pending_hash_after": pending_hash_after, "profile": pending_status, "session": pending_session, "password_grant": pending_grant_st},
    )

    passed = sum(1 for item in results.values() if item["ok"])
    payload = {"passed": passed, "total": len(results), "results": results}
    path = EVID / "regressions-runtime.json"
    path.write_text(json.dumps(payload, indent=2) + "\n")
    os.chmod(path, 0o600)
    print(json.dumps({"passed": passed, "total": len(results), "failed": [name for name, item in results.items() if not item["ok"]]}))


if __name__ == "__main__":
    main()
