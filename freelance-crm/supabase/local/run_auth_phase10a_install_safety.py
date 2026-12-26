#!/usr/bin/env python3
"""Disposable Auth installation, restart, missing-hook, and rollback checks.

This script starts an isolated local Supabase stack. It does not touch
working-local, hosted Supabase, or production. It does not print secrets.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
ROOT = Path("/tmp/freelance-crm-auth-safety")
API = "http://127.0.0.1:55321"
PASSWORD = "Phase10Safe1"
PROJECT = "freelance-crm-auth-safety"


def run(cmd, cwd=None, check=True):
    return subprocess.run(cmd, cwd=cwd, check=check, text=True, capture_output=True)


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
    except Exception as exc:
        return 0, {"error": type(exc).__name__}


def write_config(enable_signup, hook_enabled):
    jsonc = ROOT / "supabase" / "config.jsonc"
    if jsonc.exists():
        jsonc.unlink()
    hook = ""
    if hook_enabled:
        hook = """
[auth.hook.before_user_created]
enabled = true
uri = "pg-functions://postgres/public/hook_guard_auth_user_created"
"""
    (ROOT / "supabase" / "config.toml").write_text(
        f"""project_id = "{PROJECT}"

[api]
enabled = true
port = 55321

[db]
port = 55322
shadow_port = 55320
major_version = 17

[studio]
enabled = false
port = 55323

[local_smtp]
enabled = true
port = 55324

[analytics]
enabled = false
port = 55327

[edge_runtime]
enabled = true
inspector_port = 55383

[auth]
enabled = true
site_url = "http://127.0.0.1:5173"
enable_signup = {"true" if enable_signup else "false"}
enable_anonymous_sign_ins = false
{hook}
[auth.email]
enable_signup = true
enable_confirmations = false
"""
    )


def status_keys():
    output = run(["supabase", "status", "-o", "json"], cwd=ROOT).stdout
    parsed = json.loads(output[output.find("{") :])
    anon = parsed.get("ANON_KEY") or parsed.get("anon_key")
    service = parsed.get("SERVICE_ROLE_KEY") or parsed.get("service_role_key")
    db_url = parsed.get("DB_URL") or parsed.get("db_url") or ""
    if not anon or not service:
        raise SystemExit("disposable status keys missing")
    return anon, service, db_url


def psql(sql):
    container = f"supabase_db_{PROJECT}"
    output = subprocess.check_output(
        ["docker", "exec", "-i", container, "psql", "-U", "postgres", "-d", "postgres", "-qAt", "-c", sql],
        text=True,
    ).strip()
    lines = [line for line in output.splitlines() if line and not line.startswith(("INSERT ", "UPDATE ", "DELETE "))]
    return "\n".join(lines)


def apply_sql(path):
    container = f"supabase_db_{PROJECT}"
    sql = Path(path).read_text()
    last_error = ""
    for _ in range(10):
        completed = subprocess.run(
            ["docker", "exec", "-i", container, "psql", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1"],
            input=sql,
            text=True,
            capture_output=True,
        )
        if completed.returncode == 0:
            return
        last_error = (completed.stderr or completed.stdout or "")[-240:]
        time.sleep(2)
    raise SystemExit("disposable SQL apply failed: " + last_error)


def restart_auth():
    run(["supabase", "stop"], cwd=ROOT, check=False)
    started = run(["supabase", "start"], cwd=ROOT, check=False)
    return started.returncode == 0, (started.stderr or started.stdout)[-400:]


def signup(anon, email):
    return call(
        "POST",
        f"{API}/auth/v1/signup",
        {"apikey": anon, "Content-Type": "application/json"},
        {"email": email, "password": PASSWORD},
    )


def user_count(email):
    return psql(f"select count(*) from auth.users where email='{email}';")


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


def main():
    results = {}
    if ROOT.exists():
        run(["supabase", "stop", "--no-backup"], cwd=ROOT, check=False)
        shutil.rmtree(ROOT)
    ROOT.mkdir(parents=True)
    init = run(["supabase", "init"], cwd=ROOT, check=False)
    if init.returncode != 0:
        raise SystemExit("disposable supabase init failed")

    write_config(enable_signup=True, hook_enabled=True)
    started, start_detail = restart_auth()
    missing_hook_fail_closed = (not started) and ("hook" in start_detail.lower() or "function" in start_detail.lower() or "before_user_created" in start_detail.lower() or "auth" in start_detail.lower())
    record(results, "missing_hook_start", started or missing_hook_fail_closed, {"started": started, "detail": start_detail[:180]})

    if started:
        anon, service, _ = status_keys()
        missing_email = "phase10a.missing.hook@localhost.test"
        st, body = signup(anon, missing_email)
        rows = user_count(missing_email)
        record(
            results,
            "missing_hook_native_signup_closed",
            rows == "0" and st >= 400,
            {"status": st, "rows": rows, "code": (body or {}).get("error_code") or (body or {}).get("msg")},
        )
    else:
        record(
            results,
            "missing_hook_native_signup_closed",
            missing_hook_fail_closed,
            {"started": False, "fail_closed": missing_hook_fail_closed, "detail": start_detail[:180]},
        )
        write_config(enable_signup=True, hook_enabled=False)
        started, start_detail = restart_auth()
        if not started:
            print(json.dumps({"passed": 0, "total": 1, "failed": ["disposable_start"], "detail": start_detail[:180], "results": results}))
            raise SystemExit(1)

    apply_sql(APP / "supabase/local/auth_phase10a_disposable_auth_guard.sql")
    write_config(enable_signup=True, hook_enabled=True)
    started, start_detail = restart_auth()
    record(results, "install_restart", started, {"started": started})
    if not started:
        print(json.dumps({"passed": sum(1 for item in results.values() if item["ok"]), "total": len(results), "failed": [name for name, item in results.items() if not item["ok"]], "results": results}))
        raise SystemExit(1)

    anon, service, _ = status_keys()
    native_email = "phase10a.native@localhost.test"
    st, body = signup(anon, native_email)
    rows = user_count(native_email)
    record(results, "installed_native_signup_closed", st >= 400 and rows == "0", {"status": st, "rows": rows})

    flagged = "phase10a.flagged@localhost.test"
    st, body = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        {"apikey": service, "Authorization": f"Bearer {service}", "Content-Type": "application/json"},
        {"email": flagged, "password": PASSWORD, "email_confirm": True, "app_metadata": {"crm_provisioned": "admin_fixture"}},
    )
    flagged_rows = user_count(flagged)
    record(results, "installed_flagged_admin_create_allowed", st == 200 and flagged_rows == "1", {"status": st, "rows": flagged_rows})

    invite_email = "phase10a.invite@localhost.test"
    psql(
        "insert into public.invitation_email_claims (email, actor_id) "
        "values ('phase10a.invite@localhost.test', '00000000-0000-0000-0000-000000000001') "
        "on conflict (email) do update set claimed_at = now();"
    )
    st, body = call(
        "POST",
        f"{API}/auth/v1/admin/generate_link",
        {"apikey": service, "Authorization": f"Bearer {service}", "Content-Type": "application/json"},
        {"type": "invite", "email": invite_email},
    )
    invited = psql(f"select (invited_at is not null)::text from auth.users where email='{invite_email}';")
    record(results, "installed_invite_allowed", st in (200, 201) and invited == "true", {"status": st, "invited": invited})

    started, _ = restart_auth()
    anon, service, _ = status_keys()
    restart_email = "phase10a.restart@localhost.test"
    st, body = signup(anon, restart_email)
    rows = user_count(restart_email)
    record(results, "restart_native_signup_closed", started and st >= 400 and rows == "0", {"status": st, "rows": rows})

    write_config(enable_signup=False, hook_enabled=False)
    started, _ = restart_auth()
    apply_sql(APP / "supabase/local/auth_phase10a_disposable_auth_guard_rollback.sql")
    anon, service, _ = status_keys()
    rollback_email = "phase10a.rollback@localhost.test"
    st, body = signup(anon, rollback_email)
    rows = user_count(rollback_email)
    guard = psql("select count(*) from pg_trigger where tgname='guard_auth_user_provisioning';")
    record(
        results,
        "rollback_native_signup_closed",
        started and rows == "0" and guard == "1",
        {"status": st, "rows": rows, "guard": guard, "signup_disabled": True},
    )

    write_config(enable_signup=True, hook_enabled=False)
    started, _ = restart_auth()
    anon, _, _ = status_keys()
    unsafe_email = "phase10a.rollback.signup.enabled@localhost.test"
    st, body = signup(anon, unsafe_email)
    rows = user_count(unsafe_email)
    record(
        results,
        "rollback_guard_blocks_if_signup_reenabled",
        started and rows == "0" and st >= 400,
        {"status": st, "rows": rows},
    )

    run(["supabase", "stop", "--no-backup"], cwd=ROOT, check=False)
    passed = sum(1 for item in results.values() if item["ok"])
    print(json.dumps({"passed": passed, "total": len(results), "failed": [name for name, item in results.items() if not item["ok"]], "results": results}))
    if passed != len(results):
        raise SystemExit(1)


if __name__ == "__main__":
    try:
        main()
    finally:
        if ROOT.exists():
            run(["supabase", "stop", "--no-backup"], cwd=ROOT, check=False)
