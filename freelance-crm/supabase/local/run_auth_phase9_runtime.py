#!/usr/bin/env python3
"""Phase 9 runtime matrix. Does not print secrets, tokens, OTPs, or mail bodies."""
from __future__ import annotations

import json
import os
import re
import subprocess
import threading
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
FIXTURE_PATH = Path("/tmp/phase9_fixtures.json")
FIXTURES = json.loads(FIXTURE_PATH.read_text()) if FIXTURE_PATH.exists() else {}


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


def anon_headers(token=None):
    headers = {
        "apikey": ANON,
        "Authorization": f"Bearer {token or ANON}",
        "Content-Type": "application/json",
        "Origin": ORIGIN,
    }
    return headers


def service_headers():
    return {
        "apikey": SERVICE,
        "Authorization": f"Bearer {SERVICE}",
        "Content-Type": "application/json",
    }


def register(payload):
    return call("POST", f"{API}/functions/v1/register-account", anon_headers(), payload)


def latest_otp(email):
    status, listing = call("GET", f"{MAILPIT}/api/v1/messages", {})
    messages = (listing or {}).get("messages") or []
    for item in messages:
        recipients = []
        for entry in item.get("To") or []:
            if isinstance(entry, dict):
                recipients.append((entry.get("Address") or "").lower())
        if email.lower() not in recipients:
            continue
        mid = item.get("ID")
        _, detail = call("GET", f"{MAILPIT}/api/v1/message/{mid}", {})
        text = (detail or {}).get("Text") or ""
        match = re.search(r"\b(\d{6})\b", text)
        return match.group(1) if match else ""
    return ""


def password_grant(email, password):
    return call(
        "POST",
        f"{API}/auth/v1/token?grant_type=password",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": email, "password": password},
    )


def rest(token, path, method="GET", body=None, extra=None):
    headers = {
        "apikey": ANON,
        "Authorization": f"Bearer {token or ANON}",
        "Content-Type": "application/json",
    }
    if extra:
        headers.update(extra)
    return call(method, f"{API}{path}", headers, body)


def record(results, name, ok, detail=None):
    results[name] = {"ok": bool(ok), "detail": detail}


def main():
    results = {}
    stamp = str(int(time.time()))
    exp_email = f"phase9.exp.{stamp}@localhost.test"
    exp_status, exp_body = register({"action": "register", "role": "employer", "fullName": "Phase9 Exp", "email": exp_email, "companyName": "Phase9 Exp Co"})
    if exp_status != 200 or (exp_body or {}).get("needsVerification") is not True:
        raise SystemExit("expiry fixture registration failed")
    FIXTURES.update({"exp_email": exp_email})
    dev_email = f"phase9.dev.{stamp}@localhost.test"
    emp_email = f"phase9.emp.{stamp}@localhost.test"
    status, body = register({"action": "register", "role": "developer", "fullName": "Phase9 Dev", "email": dev_email, "designation": "Engineer"})
    record(results, "developer_register", status == 200 and (body or {}).get("needsVerification") is True, {"status": status})
    dev_otp = latest_otp(dev_email)
    record(results, "developer_mail", bool(dev_otp) and len(dev_otp) == 6, {"otp_len": len(dev_otp or "")})
    status, body = register({"action": "resend", "email": dev_email})
    record(results, "immediate_resend", status == 429, {"status": status, "cooldown": (body or {}).get("cooldownSeconds")})
    status, body = register({"action": "verify", "email": dev_email, "token": "000000" if dev_otp != "000000" else "111111"})
    record(results, "incorrect_otp", status >= 400, {"status": status})
    status, body = register({"action": "verify", "email": dev_email, "token": dev_otp})
    record(results, "developer_verify", status == 200 and (body or {}).get("status") == "pending_verification" and (body or {}).get("needsPasswordSetup") is True, {"status": status, "account_status": (body or {}).get("status")})
    dev_token = ((body or {}).get("session") or {}).get("access_token")
    status, body = register({"action": "verify", "email": dev_email, "token": dev_otp})
    record(results, "reused_otp", status >= 400, {"status": status})
    if dev_token:
        status, body = call("POST", f"{API}/functions/v1/register-account", anon_headers(dev_token), {"action": "set_password", "password": PASSWORD, "confirmPassword": PASSWORD})
        record(results, "developer_password_setup", status == 200 and (body or {}).get("status") == "pending_approval", {"status": status, "account_status": (body or {}).get("status")})
    else:
        record(results, "developer_password_setup", False, {"session": False})
    status, body = register({"action": "register", "role": "employer", "fullName": "Phase9 Emp", "email": emp_email, "companyName": "Phase9 Co"})
    record(results, "employer_register", status == 200 and (body or {}).get("needsVerification") is True, {"status": status})
    record(results, "employer_mail", len(latest_otp(emp_email) or "") == 6, {"otp_len": len(latest_otp(emp_email) or "")})
    FIXTURES.update({"stamp": stamp, "dev_email": dev_email, "emp_email": emp_email})
    Path("/tmp/phase9_fixtures.json").write_text(json.dumps(FIXTURES))

    # Invalid registration
    cases = {
        "empty_fields": {"action": "register", "role": "developer", "fullName": "", "email": ""},
        "invalid_email": {"action": "register", "role": "developer", "fullName": "A", "email": "not-an-email"},
        "unsupported_role": {"action": "register", "role": "manager", "fullName": "A", "email": f"phase9.role.{stamp}@localhost.test"},
        "admin_role": {"action": "register", "role": "admin", "fullName": "A", "email": f"phase9.admin.{stamp}@localhost.test"},
        "client_role": {"action": "register", "role": "client", "fullName": "A", "email": f"phase9.client.{stamp}@localhost.test"},
        "modified_status": {"action": "register", "role": "developer", "status": "active", "fullName": "A", "email": f"phase9.status.{stamp}@localhost.test"},
    }
    for name, payload in cases.items():
        status, body = register(payload)
        created = psql(f"select count(*) from auth.users where email = '{payload.get('email','')}';") if payload.get("email") else "0"
        if name == "modified_status":
            record(results, name, status == 200 and body.get("needsVerification") is True, {"status": status, "profile": psql(f"select status||'|'||role from public.profiles where email='{payload['email']}';")})
        else:
            record(results, name, status >= 400 and created == "0", {"status": status, "error": (body or {}).get("error")})

    # Duplicate business emails
    before_business = psql("select count(*) from auth.users where email in ('bootcampmaterial9@gmail.com','theplanethack54@gmail.com','codextech2025@gmail.com');")
    for email, label in [
        ("codextech2025@gmail.com", "dup_admin"),
        ("theplanethack54@gmail.com", "dup_developer"),
        ("bootcampmaterial9@gmail.com", "dup_client"),
    ]:
        status, body = register({"action": "register", "role": "developer", "fullName": "Dup", "email": email})
        record(results, label, status == 409, {"status": status})
    after_business = psql("select count(*) from auth.users where email in ('bootcampmaterial9@gmail.com','theplanethack54@gmail.com','codextech2025@gmail.com');")
    record(results, "failed_registration_keeps_existing", before_business == "3" and after_business == "3", {"before": before_business, "after": after_business})

    status, body = register({"action": "register", "role": "employer", "fullName": "DupEmp", "email": emp_email})
    record(results, "dup_pending", status == 409, {"status": status})
    status, body = register({"action": "register", "role": "developer", "fullName": "Case", "email": emp_email.upper()})
    record(results, "case_variant", status == 409, {"status": status})

    # Concurrent same-role and cross-role
    conc_email = f"phase9.conc.{stamp}@localhost.test"
    outcomes = []

    def worker(role):
        outcomes.append(register({"action": "register", "role": role, "fullName": "Conc", "email": conc_email})[0])

    threads = [threading.Thread(target=worker, args=("developer",)), threading.Thread(target=worker, args=("developer",))]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    created = psql(f"select count(*) from auth.users where email='{conc_email}';")
    record(results, "concurrent_same_role", created == "1" and outcomes.count(200) == 1, {"statuses": outcomes, "users": created})

    cross_email = f"phase9.cross.{stamp}@localhost.test"
    outcomes = []
    threads = [threading.Thread(target=worker, args=("developer",)), threading.Thread(target=worker, args=("employer",))]
    # worker uses conc_email; redefine
    outcomes = []

    def worker_cross(role):
        outcomes.append(register({"action": "register", "role": role, "fullName": "Cross", "email": cross_email})[0])

    threads = [threading.Thread(target=worker_cross, args=("developer",)), threading.Thread(target=worker_cross, args=("employer",))]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    created = psql(f"select count(*) from auth.users where email='{cross_email}';")
    record(results, "concurrent_cross_role", created == "1" and outcomes.count(200) == 1, {"statuses": outcomes, "users": created})

    # Invitation collision via service-role invited user
    invite_email = f"phase9.invite.{stamp}@localhost.test"
    status, created = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        service_headers(),
        {"email": invite_email, "password": PASSWORD, "email_confirm": False, "user_metadata": {"full_name": "Invited"}, "app_metadata": {"crm_provisioned": "admin_fixture"}},
    )
    invite_id = (created or {}).get("id")
    if invite_id:
        subprocess.check_call(PSQL + ["-c", f"update public.profiles set role='developer', status='pending_approval', full_name='Invited' where id='{invite_id}';"])
        subprocess.check_call(PSQL + ["-c", f"insert into public.employees (user_id, employee_code, designation) values ('{invite_id}', 'EMP-{invite_id[:8].upper()}', 'Invite');"])
    status, body = register({"action": "register", "role": "developer", "fullName": "Public", "email": invite_email})
    still = psql(f"select count(*)||'|'||coalesce(max(status),'')||'|'||coalesce(max(account_origin),'') from public.profiles where email='{invite_email}';")
    record(results, "invitation_collision", status == 409 and still.startswith("1|pending_approval"), {"status": status, "profile": still})

    # Employer OTP remaining checks: other-account, resend cooldown already covered, wait then resend/supersede
    other = latest_otp(exp_email)
    status, body = register({"action": "verify", "email": emp_email, "token": other or "123456"})
    record(results, "otp_other_account", status >= 400, {"status": status})

    old_otp = latest_otp(emp_email)
    status, body = register({"action": "resend", "email": emp_email})
    record(results, "resend_before_30", status == 429, {"status": status, "cooldown": (body or {}).get("cooldownSeconds")})

    # status endpoint after refresh-like call
    status, body = register({"action": "status", "email": emp_email})
    record(results, "refresh_status_cooldown", status == 200 and int((body or {}).get("cooldownSeconds") or 0) > 0, {"cooldown": (body or {}).get("cooldownSeconds")})

    time.sleep(31)
    first = []
    second = []

    def resend_once(bucket):
        bucket.append(register({"action": "resend", "email": emp_email}))

    t1 = threading.Thread(target=resend_once, args=(first,))
    t2 = threading.Thread(target=resend_once, args=(second,))
    t1.start()
    t2.start()
    t1.join()
    t2.join()
    statuses = [first[0][0], second[0][0]]
    record(results, "resend_after_cooldown", 200 in statuses, {"statuses": statuses})
    record(results, "concurrent_resend", statuses.count(200) == 1 and statuses.count(429) == 1, {"statuses": statuses})

    new_otp = latest_otp(emp_email)
    status, body = register({"action": "verify", "email": emp_email, "token": old_otp})
    record(results, "superseded_otp", status >= 400, {"status": status})

    # excessive attempts on a dedicated account
    attempt_email = f"phase9.attempts.{stamp}@localhost.test"
    register({"action": "register", "role": "developer", "fullName": "Attempts", "email": attempt_email})
    attempt_statuses = []
    for _ in range(6):
        attempt_statuses.append(register({"action": "verify", "email": attempt_email, "token": "000000"})[0])
    record(results, "excessive_attempts", attempt_statuses[-1] == 429, {"statuses": attempt_statuses})

    # verify employer with new otp
    status, body = register({"action": "verify", "email": emp_email, "token": new_otp})
    emp_token = ((body or {}).get("session") or {}).get("access_token")
    record(results, "employer_verify", status == 200 and (body or {}).get("status") == "pending_verification" and (body or {}).get("role") == "employer", {"status": status, "account_status": (body or {}).get("status")})
    if emp_token:
        status, body = call("POST", f"{API}/functions/v1/register-account", anon_headers(emp_token), {"action": "set_password", "password": PASSWORD, "confirmPassword": PASSWORD})
        record(results, "employer_password_setup", status == 200 and (body or {}).get("status") == "pending_approval", {"status": status, "account_status": (body or {}).get("status")})
    else:
        record(results, "employer_password_setup", False, {"session": False})

    # Sign-in and authorization for pending_approval developer
    grant_status, grant = password_grant(dev_email, PASSWORD)
    token = (grant or {}).get("access_token")
    record(results, "signin_after_verification", grant_status == 200 and bool(token), {"status": grant_status})
    profile_status = psql(f"select status from public.profiles where email='{dev_email}';")
    record(results, "pending_approval_status", profile_status == "pending_approval", {"status": profile_status})

    if token:
        checks = {}
        for table in ["projects", "tasks", "clients", "employees", "employers", "invoices", "salary_records", "invoice_payments", "access_grants"]:
            st, body = rest(token, f"/rest/v1/{table}?select=id&limit=5")
            rows = body if isinstance(body, list) else []
            checks[table] = {"status": st, "rows": len(rows) if isinstance(body, list) else None}
        st, body = rest(token, "/rest/v1/rpc/admin_read_projects", method="POST", body={})
        checks["admin_read_projects"] = {"status": st}
        st, body = rest(token, "/rest/v1/rpc/activate_invited_account", method="POST", body={})
        checks["activate_invited_account"] = {"status": st, "message": (body or {}).get("message") if isinstance(body, dict) else None}
        st, body = rest(token, "/rest/v1/profiles?id=eq." + psql(f"select id from public.profiles where email='{dev_email}';"), method="PATCH", body={"status": "active"}, extra={"Prefer": "return=representation"})
        after = psql(f"select status from public.profiles where email='{dev_email}';")
        checks["self_activate"] = {"status": st, "after": after}
        st, body = rest(token, "/rest/v1/profiles?id=eq." + psql(f"select id from public.profiles where email='{dev_email}';"), method="PATCH", body={"role": "admin"}, extra={"Prefer": "return=representation"})
        after_role = psql(f"select role from public.profiles where email='{dev_email}';")
        checks["self_role"] = {"status": st, "after": after_role}
        st, body = rest(token, "/rest/v1/profiles?id=eq." + psql(f"select id from public.profiles where email='{dev_email}';"), method="PATCH", body={"account_origin": "invite"}, extra={"Prefer": "return=representation"})
        after_origin = psql(f"select account_origin from public.profiles where email='{dev_email}';")
        checks["self_origin"] = {"status": st, "after": after_origin}
        st, body = call("PUT", f"{API}/auth/v1/user", {"apikey": ANON, "Authorization": f"Bearer {token}", "Content-Type": "application/json"}, {"data": {"role": "admin", "status": "active"}})
        meta_role = psql(f"select role||'|'||status from public.profiles where email='{dev_email}';")
        checks["metadata"] = {"status": st, "profile": meta_role}
        st, body = rest(token, "/storage/v1/object/list/project-files", method="POST", body={"prefix": "", "limit": 5})
        checks["storage"] = {"status": st, "count": len(body) if isinstance(body, list) else None}
        st, body = call("POST", f"{API}/functions/v1/create-developer", anon_headers(token), {"fullName": "Nope", "email": f"phase9.invitee.{stamp}@localhost.test"})
        checks["invite_create"] = {"status": st}
        record(results, "pending_approval_authorization", after == "pending_approval" and after_role == "developer" and after_origin == "public" and meta_role == "developer|pending_approval" and checks["activate_invited_account"]["status"] >= 400, checks)

    # pending verification sign-in and REST
    grant_status, grant = password_grant(exp_email, PASSWORD)
    vtoken = (grant or {}).get("access_token")
    refresh = (grant or {}).get("refresh_token")
    error_code = (grant or {}).get("error_code") or (grant or {}).get("error") or (grant or {}).get("msg")
    still = psql(f"select status from public.profiles where email='{exp_email}';")
    record(
        results,
        "signin_pending_verification",
        grant_status == 400 and not vtoken and not refresh and error_code == "invalid_credentials" and still == "pending_verification",
        {"status": grant_status, "error": error_code, "session": bool(vtoken), "account_status": still},
    )
    if vtoken:
        st, body = rest(vtoken, "/rest/v1/projects?select=id&limit=5")
        rows = body if isinstance(body, list) else []
        st2, body2 = rest(vtoken, "/rest/v1/rpc/complete_public_email_verification", method="POST", body={})
        record(results, "pending_verification_authorization", (not rows) and still == "pending_verification", {"projects": st, "rows": len(rows), "complete_rpc": st2, "status": still})
    else:
        record(results, "pending_verification_authorization", still == "pending_verification", {"session": False, "status": still})

    # anonymous REST
    st, body = rest(None, "/rest/v1/projects?select=id&limit=5")
    record(results, "anonymous_rest", st in (401, 403) or body == [], {"status": st, "rows": len(body) if isinstance(body, list) else None})

    # native signup still disabled
    st, body = call("POST", f"{API}/auth/v1/signup", {"apikey": ANON, "Content-Type": "application/json"}, {"email": f"phase9.native.{stamp}@localhost.test", "password": PASSWORD})
    native_rows = psql(f"select count(*) from auth.users where email='phase9.native.{stamp}@localhost.test';")
    record(results, "native_signup_disabled", st in (400, 403, 422, 500) and native_rows == "0", {"status": st, "code": (body or {}).get("error_code") or (body or {}).get("msg"), "rows": native_rows})

    # direct RPC without auth
    st, body = rest(None, "/rest/v1/rpc/complete_public_email_verification", method="POST", body={})
    record(results, "anon_complete_rpc", st >= 400, {"status": st})
    st, body = rest(None, "/rest/v1/rpc/claim_registration_otp_send", method="POST", body={"p_email": emp_email})
    record(results, "anon_claim_rpc", st >= 400, {"status": st})

    # expiry fixture remains pending until genuine wait
    exp_state = psql(f"select p.status||'|'||extract(epoch from (now() - s.last_sent_at)) from public.profiles p join public.registration_otp_state s on s.user_id = p.id where p.email='{exp_email}';")
    record(results, "expiry_challenge_issued", exp_state.startswith("pending_verification"), {"state": exp_state})

    passed = sum(1 for item in results.values() if item["ok"])
    payload = {"passed": passed, "total": len(results), "results": results}
    path = EVID / "runtime-matrix.json"
    path.write_text(json.dumps(payload, indent=2) + "\n")
    os.chmod(path, 0o600)
    print(json.dumps({"passed": passed, "total": len(results), "failed": [name for name, item in results.items() if not item["ok"]]}))


if __name__ == "__main__":
    main()
