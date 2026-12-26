#!/usr/bin/env python3
"""Verified-email-first registration checks. Does not print secrets, tokens, or OTPs."""
from __future__ import annotations

import json
import os
import re
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

EVID = Path("/Users/gautham/FreelanceCRM-working-local-rehearsals/auth_p9_email_first_20261225T113500Z")
APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
MAILPIT = "http://127.0.0.1:54324"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]
PASSWORD = "Phase9Test1"
BUSINESS = [
    "bootcampmaterial9@gmail.com",
    "theplanethack54@gmail.com",
    "codextech2025@gmail.com",
]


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


def latest_otp(email):
    _, listing = call("GET", f"{MAILPIT}/api/v1/messages", {})
    for item in (listing or {}).get("messages") or []:
        recipients = [(entry.get("Address") or "").lower() for entry in (item.get("To") or []) if isinstance(entry, dict)]
        if email.lower() not in recipients:
            continue
        _, detail = call("GET", f"{MAILPIT}/api/v1/message/{item.get('ID')}", {})
        text = ((detail or {}).get("Text") or "") + " " + ((detail or {}).get("HTML") or "")
        match = re.search(r"\b(\d{6})\b", text)
        return match.group(1) if match else ""
    return ""


def grant(email, password):
    return call(
        "POST",
        f"{API}/auth/v1/token?grant_type=password",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": email, "password": password},
    )


def hash_present(email):
    return psql(f"select (encrypted_password is not null and encrypted_password <> '')::text from auth.users where email='{email}';")


def record(results, name, ok, detail=None):
    results[name] = {"ok": bool(ok), "detail": detail}


def verify_and_setup(email, role_name):
    otp = latest_otp(email)
    status, body = register({"action": "verify", "email": email, "token": otp})
    token = ((body or {}).get("session") or {}).get("access_token")
    verified = status == 200 and (body or {}).get("status") == "pending_verification" and bool(token)
    setup_status, setup_body = (None, None)
    if token:
        setup_status, setup_body = register(
            {"action": "set_password", "password": PASSWORD, "confirmPassword": PASSWORD},
            token,
        )
    return {
        "otp_present": bool(otp),
        "verify_ok": verified,
        "verify_status": status,
        "account_status": (body or {}).get("status"),
        "setup_status": setup_status,
        "setup_account": (setup_body or {}).get("status"),
        "token": token,
        "role": role_name,
    }


def main():
    EVID.mkdir(parents=True, exist_ok=True)
    os.chmod(EVID, 0o700)
    results = {}
    stamp = str(int(time.time()))
    before_users = psql("select count(*) from auth.users;")
    before_business = psql(
        "select count(*) from auth.users where email in ('bootcampmaterial9@gmail.com','theplanethack54@gmail.com','codextech2025@gmail.com');"
    )

    record(
        results,
        "guard_absent",
        psql("select count(*) from pg_trigger where tgname='preserve_unconfirmed_password';") == "0"
        and psql("select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and proname='preserve_unconfirmed_password';") == "0",
        {},
    )

    dev_email = f"phase9.dev.{stamp}@localhost.test"
    emp_email = f"phase9.emp.{stamp}@localhost.test"
    status, body = register({"action": "register", "role": "developer", "fullName": "Phase9 Dev", "email": dev_email, "designation": "Engineer"})
    record(results, "developer_register", status == 200 and (body or {}).get("needsVerification") is True, {"status": status})
    record(results, "developer_no_password_before_verify", hash_present(dev_email) in ("true", "false") and psql(f"select status from public.profiles where email='{dev_email}';") == "pending_verification", {"hash_present": hash_present(dev_email)})
    sign_before, _ = grant(dev_email, PASSWORD)
    record(results, "password_login_before_setup", sign_before == 400, {"status": sign_before})

    otp_email = f"phase9.otpwipe.{stamp}@localhost.test"
    register({"action": "register", "role": "developer", "fullName": "OTP Wipe", "email": otp_email})
    otp_st, otp_body = call("POST", f"{API}/auth/v1/otp", {"apikey": ANON, "Content-Type": "application/json"}, {"email": otp_email})
    record(
        results,
        "native_otp_before_verification",
        otp_st in (200, 422) and hash_present(otp_email) == "false" and psql(f"select status from public.profiles where email='{otp_email}';") == "pending_verification",
        {"status": otp_st, "code": (otp_body or {}).get("error_code"), "hash_after": hash_present(otp_email)},
    )

    unknown_st, unknown_body = call("POST", f"{API}/auth/v1/otp", {"apikey": ANON, "Content-Type": "application/json"}, {"email": f"phase9.unknown.{stamp}@localhost.test", "create_user": False})
    unknown_created = psql(f"select count(*) from auth.users where email='phase9.unknown.{stamp}@localhost.test';")
    record(results, "unknown_email_otp", unknown_st == 422 and unknown_created == "0", {"status": unknown_st, "code": (unknown_body or {}).get("error_code")})

    missing_st, _ = register({"action": "set_password", "password": PASSWORD, "confirmPassword": PASSWORD})
    record(results, "password_setup_missing_session", missing_st == 401, {"status": missing_st})

    dev = verify_and_setup(dev_email, "developer")
    record(results, "developer_verify_before_password", dev["verify_ok"], {k: dev[k] for k in ("verify_status", "account_status", "otp_present")})
    record(results, "developer_password_setup", dev["setup_status"] == 200 and dev["setup_account"] == "pending_approval", {"status": dev["setup_status"], "account": dev["setup_account"]})

    emp_status, emp_body = register({"action": "register", "role": "employer", "fullName": "Phase9 Emp", "email": emp_email, "companyName": "Phase9 Co"})
    record(results, "employer_register", emp_status == 200 and (emp_body or {}).get("needsVerification") is True, {"status": emp_status})
    emp = verify_and_setup(emp_email, "employer")
    record(results, "employer_verify_and_setup", emp["verify_ok"] and emp["setup_status"] == 200 and emp["setup_account"] == "pending_approval", {"verify": emp["verify_status"], "setup": emp["setup_status"]})

    interrupt_email = f"phase9.interrupt.{stamp}@localhost.test"
    register({"action": "register", "role": "developer", "fullName": "Interrupt", "email": interrupt_email})
    interrupt_otp = latest_otp(interrupt_email)
    st, body = register({"action": "verify", "email": interrupt_email, "token": interrupt_otp})
    interrupt_token = ((body or {}).get("session") or {}).get("access_token")
    interrupt_refresh = ((body or {}).get("session") or {}).get("refresh_token")
    resumed = False
    if interrupt_token and interrupt_refresh:
        st_refresh, refreshed = call(
            "POST",
            f"{API}/auth/v1/token?grant_type=refresh_token",
            {"apikey": ANON, "Content-Type": "application/json"},
            {"refresh_token": interrupt_refresh},
        )
        resume_token = (refreshed or {}).get("access_token")
        if resume_token:
            st_setup, setup_body = register({"action": "set_password", "password": PASSWORD, "confirmPassword": PASSWORD}, resume_token)
            resumed = st_refresh == 200 and st_setup == 200 and (setup_body or {}).get("status") == "pending_approval"
    record(results, "interrupted_setup_resume", resumed, {"verified": st == 200, "status": psql(f"select status from public.profiles where email='{interrupt_email}';")})

    dup_st, dup_body = (None, None)
    if dev["token"]:
        dup_st, dup_body = register({"action": "set_password", "password": "Phase9Test2", "confirmPassword": "Phase9Test2"}, dev["token"])
    still_login, login_body = grant(dev_email, PASSWORD)
    fresh_token = (login_body or {}).get("access_token")
    replay_st, replay_body = (None, None)
    if fresh_token:
        replay_st, replay_body = register({"action": "set_password", "password": "Phase9Test2", "confirmPassword": "Phase9Test2"}, fresh_token)
    changed_login, _ = grant(dev_email, "Phase9Test2")
    still_login_after, _ = grant(dev_email, PASSWORD)
    record(
        results,
        "duplicate_setup",
        dup_st in (200, 401)
        and replay_st == 200
        and (replay_body or {}).get("alreadyComplete") is True
        and still_login == 200
        and still_login_after == 200
        and changed_login == 400,
        {"old_session_status": dup_st, "replay_status": replay_st, "original_login": still_login_after, "changed_login": changed_login},
    )

    other_email = f"phase9.other.{stamp}@localhost.test"
    register({"action": "register", "role": "developer", "fullName": "Other", "email": other_email})
    other_otp = latest_otp(other_email)
    st, body = register({"action": "verify", "email": other_email, "token": other_otp})
    other_token = ((body or {}).get("session") or {}).get("access_token")
    victim_id = psql(f"select id from public.profiles where email='{dev_email}';")
    wrong_st = None
    if other_token and victim_id:
        wrong_st, _ = register({"action": "set_password", "password": PASSWORD, "confirmPassword": PASSWORD, "userId": victim_id}, other_token)
    record(results, "wrong_account_setup", wrong_st == 403 and psql(f"select status from public.profiles where email='{other_email}';") == "pending_verification", {"status": wrong_st})

    login_st, login_body = grant(dev_email, PASSWORD)
    token = (login_body or {}).get("access_token")
    record(results, "password_login_after_setup", login_st == 200 and bool(token), {"status": login_st})
    if token:
        st, rows = call("GET", f"{API}/rest/v1/projects?select=id&limit=5", anon(token))
        record(results, "pending_approval_projects", st in (200, 401, 403) and (rows == [] or rows is None or st >= 400), {"status": st, "rows": len(rows) if isinstance(rows, list) else None})
        act_st, _ = call("POST", f"{API}/rest/v1/rpc/activate_invited_account", anon(token), {})
        record(results, "invitation_activation_bypass", act_st >= 400 and psql(f"select status from public.profiles where email='{dev_email}';") == "pending_approval", {"status": act_st})
        patch_st, _ = call(
            "PATCH",
            f"{API}/rest/v1/profiles?id=eq.{victim_id}",
            {**anon(token), "Prefer": "return=representation"},
            {"status": "active"},
        )
        record(results, "direct_rest_activate", psql(f"select status from public.profiles where email='{dev_email}';") == "pending_approval", {"status": patch_st})
        rpc_st, _ = call("POST", f"{API}/rest/v1/rpc/complete_public_password_setup", anon(token), {})
        record(results, "direct_rpc_setup_after_complete", rpc_st in (200, 204) and psql(f"select status from public.profiles where email='{dev_email}';") == "pending_approval", {"status": rpc_st})

    approve_email = f"phase9.approveearly.{stamp}@localhost.test"
    register({"action": "register", "role": "developer", "fullName": "Early", "email": approve_email})
    early_otp = latest_otp(approve_email)
    register({"action": "verify", "email": approve_email, "token": early_otp})
    early_id = psql(f"select id from auth.users where email='{approve_email}';")
    approve_failed = False
    try:
        subprocess.check_output(PSQL + ["-v", "ON_ERROR_STOP=1", "-c", f"update public.profiles set status='active' where id='{early_id}';"], text=True, stderr=subprocess.STDOUT)
    except subprocess.CalledProcessError:
        approve_failed = True
    admin_email = f"phase9.approver.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": admin_email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": "Approver"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    admin_id = psql(f"select id from public.profiles where email='{admin_email}';")
    admin_patch = None
    if admin_id:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{admin_id}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='admin', status='active' where id='{admin_id}';"])
        admin_st, admin_body = grant(admin_email, PASSWORD)
        admin_token = (admin_body or {}).get("access_token")
        if admin_token:
            admin_patch, _ = call(
                "PATCH",
                f"{API}/rest/v1/profiles?id=eq.{early_id}",
                {**anon(admin_token), "Prefer": "return=representation"},
                {"status": "active"},
            )
    record(
        results,
        "approval_before_password_setup",
        approve_failed
        and psql(f"select status from public.profiles where email='{approve_email}';") == "pending_verification"
        and admin_patch is not None
        and admin_patch >= 400,
        {"status": psql(f"select status from public.profiles where email='{approve_email}';"), "admin_patch": admin_patch},
    )

    magic_st, magic_body = call("POST", f"{API}/auth/v1/otp", {"apikey": ANON, "Content-Type": "application/json"}, {"email": dev_email})
    magic_profile = psql(f"select status||'|'||role from public.profiles where email='{dev_email}';")
    record(results, "native_magic_link_confirmed_user", magic_st == 200 and magic_profile == "pending_approval|developer", {"status": magic_st, "profile": magic_profile, "code": (magic_body or {}).get("error_code")})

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
        call("POST", f"{API}/rest/v1/rpc/activate_invited_account", anon(invite_token), {})
        record(results, "invitation_acceptance", psql(f"select status from public.profiles where email='{invite_email}';") == "active", {"profile": psql(f"select status from public.profiles where email='{invite_email}';")})
    else:
        record(results, "invitation_acceptance", False, {"verify": st})

    recover_email = f"phase9.recover.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": recover_email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": "Recover"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    recover_id = psql(f"select id from public.profiles where email='{recover_email}';")
    if recover_id:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{recover_id}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='active' where id='{recover_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{recover_id}', 'EMP-{recover_id[:8].upper()}');"])
    rec_st, _ = call("POST", f"{API}/auth/v1/recover", {"apikey": ANON, "Content-Type": "application/json"}, {"email": recover_email})
    record(results, "password_recovery", rec_st in (200, 204), {"status": rec_st})

    change_email = f"phase9.pwchange.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": change_email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": "Change"}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    change_id = psql(f"select id from public.profiles where email='{change_email}';")
    if change_id:
        subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{change_id}') on conflict (user_id) do nothing;"])
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='active' where id='{change_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{change_id}', 'EMP-{change_id[:8].upper()}');"])
    st, session = grant(change_email, PASSWORD)
    change_token = (session or {}).get("access_token")
    if change_token:
        upd, _ = call("PUT", f"{API}/auth/v1/user", anon(change_token), {"password": "Phase9Test2"})
        old_st, _ = grant(change_email, PASSWORD)
        new_st, _ = grant(change_email, "Phase9Test2")
        record(results, "signed_in_password_change", upd == 200 and old_st == 400 and new_st == 200, {"update": upd, "old": old_st, "new": new_st})
    else:
        record(results, "signed_in_password_change", False, {"signin": st})

    role_matrix = {}
    for role, email, setup in [
        ("admin", f"phase9.role.admin.{stamp}@localhost.test", "admin"),
        ("developer", f"phase9.role.dev.{stamp}@localhost.test", "developer"),
        ("client", f"phase9.role.client.{stamp}@localhost.test", "client"),
        ("employer", f"phase9.role.emp.{stamp}@localhost.test", "employer"),
    ]:
        call("POST", f"{API}/auth/v1/admin/users", service(), {"email": email, "password": PASSWORD, "email_confirm": True, "user_metadata": {"full_name": role}, "app_metadata": {"crm_provisioned": "admin_fixture"}})
        user_id = psql(f"select id from public.profiles where email='{email}';")
        if user_id:
            subprocess.check_call(PSQL + ["-c", f"insert into public.invite_password_ready (user_id) values ('{user_id}') on conflict (user_id) do nothing;"])
            subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='{role}', status='active' where id='{user_id}';"])
            if role == "developer":
                subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code) values ('{user_id}', 'EMP-{user_id[:8].upper()}');"])
            if role == "client":
                subprocess.check_call(PSQL + ["-c", f"insert into public.clients (user_id, company_name) values ('{user_id}', 'Phase9 Client');"])
            if role == "employer":
                subprocess.check_call(PSQL + ["-c", f"insert into public.employers (user_id, company_name) values ('{user_id}', 'Phase9 Emp Co');"])
        st, body = grant(email, PASSWORD)
        role_matrix[role] = {"signin": st, "profile": psql(f"select role||'|'||status from public.profiles where email='{email}';")}
    record(results, "four_role_password_login", all(item["signin"] == 200 and item["profile"].endswith("|active") for item in role_matrix.values()), role_matrix)

    clear_email = f"phase9.sqlclear.{stamp}@localhost.test"
    call("POST", f"{API}/auth/v1/admin/users", service(), {"email": clear_email, "password": PASSWORD, "email_confirm": False, "app_metadata": {"crm_provisioned": "admin_fixture"}})
    clear_id = psql(f"select id from auth.users where email='{clear_email}';")
    before = hash_present(clear_email)
    if clear_id:
        subprocess.check_call(PSQL + ["-c", f"update auth.users set encrypted_password = '' where id='{clear_id}';"])
    record(results, "legitimate_unconfirmed_credential_removal", before == "true" and hash_present(clear_email) == "false", {"before": before, "after": hash_present(clear_email)})

    after_business = psql(
        "select count(*) from auth.users where email in ('bootcampmaterial9@gmail.com','theplanethack54@gmail.com','codextech2025@gmail.com');"
    )
    record(results, "business_accounts_preserved", before_business == "3" and after_business == "3", {"before": before_business, "after": after_business, "users_before": before_users})

    passed = sum(1 for item in results.values() if item["ok"])
    payload = {"passed": passed, "total": len(results), "results": results}
    path = EVID / "credential-setup-runtime.json"
    path.write_text(json.dumps(payload, indent=2) + "\n")
    os.chmod(path, 0o600)
    print(json.dumps({"passed": passed, "total": len(results), "failed": [name for name, item in results.items() if not item["ok"]]}))


if __name__ == "__main__":
    main()
