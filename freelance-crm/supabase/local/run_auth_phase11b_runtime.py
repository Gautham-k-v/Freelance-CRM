#!/usr/bin/env python3
"""Phase 11B local runtime checks. Does not print secrets, tokens, or passwords."""
from __future__ import annotations

import json
import subprocess
import threading
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]
PASSWORD = "Phase11bTest1"


def env_value(path, key):
    for line in Path(path).read_text().splitlines():
        if line.startswith(key + "="):
            return line.split("=", 1)[1].strip()
    raise SystemExit("missing " + key)


ANON = env_value(APP / ".env.local", "VITE_SUPABASE_ANON_KEY")
SERVICE = env_value(APP / "supabase/functions/.env.local", "SUPABASE_SERVICE_ROLE_KEY")


def psql(sql):
    output = subprocess.check_output(PSQL + ["-v", "ON_ERROR_STOP=1", "-qAt", "-c", sql], text=True).strip()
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


def service_headers():
    return {
        "apikey": SERVICE,
        "Authorization": f"Bearer {SERVICE}",
        "Content-Type": "application/json",
    }


def user_headers(token):
    return {
        "apikey": ANON,
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
        "Origin": ORIGIN,
    }


def create_user(email, password):
    status, body = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        service_headers(),
        {
            "email": email,
            "password": password,
            "email_confirm": True,
            "app_metadata": {"crm_provisioned": "admin_fixture"},
        },
    )
    if status not in (200, 201) or not body or not body.get("id"):
        raise SystemExit("fixture user create failed status=" + str(status))
    return body["id"]


def create_invited_user(email):
    status, body = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        service_headers(),
        {
            "email": email,
            "email_confirm": False,
            "user_metadata": {"full_name": "Phase 11B invited"},
            "app_metadata": {"crm_provisioned": "admin_fixture"},
        },
    )
    if status not in (200, 201) or not body or not body.get("id"):
        raise SystemExit("invited fixture create failed status=" + str(status))
    return body["id"]


def delete_user(user_id):
    call("DELETE", f"{API}/auth/v1/admin/users/{user_id}", service_headers())


def sign_in(email, password):
    status, body = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=password",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": email, "password": password},
    )
    if status != 200 or not body or not body.get("access_token"):
        return None
    return body["access_token"]


def rpc(token, name, payload):
    headers = user_headers(token) if token else {
        "apikey": ANON,
        "Authorization": f"Bearer {ANON}",
        "Content-Type": "application/json",
        "Origin": ORIGIN,
    }
    return call("POST", f"{API}/rest/v1/rpc/{name}", headers, payload)


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


def baseline():
    return {
        "users": psql("select count(*) from auth.users"),
        "google": psql("select count(*) from auth.identities where provider='google'"),
        "pending_public_devs": psql(
            "select count(*) from public.profiles where role='developer' and status='pending_approval' and account_origin='public'"
        ),
        "public_employer": psql(
            "select status from public.profiles where id='6000e935-58dc-4b73-8775-097b69129ebb'"
        ),
        "invited_employer": psql(
            "select status from public.profiles where id='c3723a67-2595-441e-b06f-fc493d9e2cc0'"
        ),
    }


def main():
    results = {}
    before = baseline()
    marker = "phase11b-http-" + uuid.uuid4().hex[:8]
    created = []
    try:
        admin_email = f"{marker}-admin@example.invalid"
        developer_email = f"{marker}-developer@example.invalid"
        employer_email = f"{marker}-employer@example.invalid"
        client_email = f"{marker}-client@example.invalid"
        public_email = f"{marker}-public@example.invalid"
        invited_email = f"{marker}-invited@example.invalid"
        inactive_email = f"{marker}-inactive@example.invalid"

        admin_id = create_user(admin_email, PASSWORD)
        created.append(admin_id)
        developer_id = create_user(developer_email, PASSWORD)
        created.append(developer_id)
        employer_id = create_user(employer_email, PASSWORD)
        created.append(employer_id)
        client_id = create_user(client_email, PASSWORD)
        created.append(client_id)
        public_id = create_user(public_email, PASSWORD)
        created.append(public_id)
        invited_id = create_invited_user(invited_email)
        created.append(invited_id)
        inactive_id = create_user(inactive_email, PASSWORD)
        created.append(inactive_id)

        psql(
            f"""
            insert into public.invite_password_ready (user_id) values
              ('{admin_id}'),
              ('{developer_id}'),
              ('{employer_id}'),
              ('{client_id}'),
              ('{inactive_id}'),
              ('{public_id}')
            on conflict (user_id) do nothing;
            update public.profiles set role='admin', status='active' where id='{admin_id}';
            update public.profiles set role='developer', status='active' where id='{developer_id}';
            update public.profiles set role='employer', status='active' where id='{employer_id}';
            update public.profiles set role='client', status='active' where id='{client_id}';
            update public.profiles set role='admin', status='inactive' where id='{inactive_id}';
            update public.profiles set role='developer', status='pending_approval', account_origin='public' where id='{public_id}';
            update public.profiles set role='developer', status='pending_approval', account_origin=null where id='{invited_id}';
            insert into public.employees (user_id, employee_code) values
              ('{developer_id}', 'P11H-DEV'),
              ('{public_id}', 'P11H-PUB'),
              ('{invited_id}', 'P11H-INV')
            on conflict do nothing;
            insert into public.employers (user_id, company_name) values ('{employer_id}', 'Phase 11B HTTP')
            on conflict do nothing;
            insert into public.clients (user_id, company_name) values ('{client_id}', 'Phase 11B HTTP')
            on conflict do nothing;
            insert into public.registration_setup_state (user_id, email_verified_at, password_ready_at)
            values ('{public_id}', now(), now())
            on conflict (user_id) do update
              set email_verified_at = excluded.email_verified_at,
                  password_ready_at = excluded.password_ready_at;
            """
        )

        admin_token = sign_in(admin_email, PASSWORD)
        developer_token = sign_in(developer_email, PASSWORD)
        employer_token = sign_in(employer_email, PASSWORD)
        client_token = sign_in(client_email, PASSWORD)
        inactive_token = sign_in(inactive_email, PASSWORD)

        patch_headers = user_headers(admin_token)
        patch_headers["Prefer"] = "return=representation"
        st, body = call(
            "PATCH",
            f"{API}/rest/v1/profiles?id=eq.{public_id}",
            patch_headers,
            {"status": "rejected"},
        )
        public_status = psql(f"select status from public.profiles where id='{public_id}'")
        record(
            results,
            "http_direct_status_write_denied",
            st in (400, 401, 403, 409) and public_status == "pending_approval" and (
                isinstance(body, dict) and "approval contract" in str(body).lower()
                or st in (401, 403)
            ),
            f"status={st} account={public_status}",
        )
        record(results, "http_direct_status_write_unchanged", public_status == "pending_approval", public_status)

        st, body = rpc(admin_token, "admin_list_account_readiness", {"p_user_ids": [public_id, invited_id]})
        record(
            results,
            "http_admin_readiness",
            st == 200 and isinstance(body, list) and any(row.get("user_id") == public_id and row.get("approval_eligible") for row in body),
            f"status={st}",
        )

        for name, token in (
            ("http_developer_readiness_denied", developer_token),
            ("http_employer_readiness_denied", employer_token),
            ("http_client_readiness_denied", client_token),
            ("http_inactive_admin_readiness_denied", inactive_token),
            ("http_anon_readiness_denied", None),
        ):
            st, body = rpc(token, "admin_list_account_readiness", {"p_user_ids": [public_id]})
            record(results, name, st in (401, 403, 404) or (isinstance(body, dict) and "active administrator" in str(body).lower()), f"status={st}")

        st, body = call(
            "POST",
            f"{API}/functions/v1/create-developer",
            user_headers(admin_token),
            {"action": "resend", "userId": public_id},
        )
        record(
            results,
            "public_invite_resend_denied",
            st == 409 and "Public registrations cannot receive an invitation resend." in str(body),
            f"status={st}",
        )

        st, body = call(
            "POST",
            f"{API}/functions/v1/create-developer",
            user_headers(admin_token),
            {"action": "resend", "userId": invited_id},
        )
        record(
            results,
            "invited_resend_preserved",
            st == 200 and (body or {}).get("ok") is True,
            f"status={st} error={(body or {}).get('error') if isinstance(body, dict) else ''}",
        )
        invited_status = psql(f"select status from public.profiles where id='{invited_id}'")
        record(results, "invited_resend_did_not_change_status", invited_status == "pending_approval", invited_status)

        outcomes = []

        def apply(new_status):
            st, body = rpc(
                admin_token,
                "admin_apply_account_status",
                {
                    "p_user_id": public_id,
                    "p_expected_status": "pending_approval",
                    "p_new_status": new_status,
                    "p_reason": "concurrent" if new_status == "rejected" else None,
                },
            )
            outcomes.append((new_status, st, body))

        threads = [threading.Thread(target=apply, args=("active",)), threading.Thread(target=apply, args=("rejected",))]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        successes = [item for item in outcomes if item[1] == 200 and isinstance(item[2], dict) and item[2].get("ok") is True]
        conflicts = [item for item in outcomes if isinstance(item[2], dict) and item[2].get("code") == "conflict"]
        final_status = psql(f"select status from public.profiles where id='{public_id}'")
        audit_count = psql(f"select count(*) from public.account_lifecycle_audit where target_user_id='{public_id}'")
        notice_count = psql(
            f"select count(*) from public.notifications where recipient_user_id='{public_id}' and event_type in ('account.approved','account.rejected')"
        )
        record(results, "concurrent_one_winner", len(successes) == 1 and final_status in ("active", "rejected"), f"status={final_status} successes={len(successes)}")
        record(results, "concurrent_conflict", len(conflicts) == 1 or (len(successes) == 1 and len(outcomes) == 2), f"conflicts={len(conflicts)}")
        record(results, "concurrent_single_audit", audit_count == "1", f"audit={audit_count}")
        record(results, "concurrent_single_notification", notice_count == "1", f"notices={notice_count}")

        rollback_id = public_id
        before_audit = psql(f"select count(*) from public.account_lifecycle_audit where target_user_id='{rollback_id}'")
        psql(
            f"""
            begin;
            select set_config('request.jwt.claim.sub', '{admin_id}', true);
            select set_config('request.jwt.claim.role', 'authenticated', true);
            set local role authenticated;
            select public.admin_apply_account_status('{invited_id}', 'pending_approval', 'rejected', 'rollback');
            rollback;
            """
        )
        after_status = psql(f"select status from public.profiles where id='{invited_id}'")
        after_audit = psql(f"select count(*) from public.account_lifecycle_audit where target_user_id='{invited_id}'")
        after_notice = psql(f"select count(*) from public.notifications where recipient_user_id='{invited_id}'")
        record(
            results,
            "rollback_leaves_no_audit_or_notice",
            after_status == "pending_approval" and after_audit == "0" and after_notice == "0",
            f"status={after_status} audit={after_audit} notices={after_notice} prior={before_audit}",
        )

        hook = psql("select pg_get_functiondef('public.hook_guard_auth_user_created(jsonb)'::regprocedure)")
        record(results, "google_self_signup_still_closed", "Google account creation requires a trusted registration request." in hook, "hook")
        record(results, "native_signup_still_closed", "Native email registration is closed." in hook, "hook")
    finally:
        for user_id in created:
            psql(f"delete from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}'")
            psql(f"delete from public.account_lifecycle_audit where target_user_id='{user_id}' or actor_user_id='{user_id}'")
            psql(f"delete from public.registration_setup_state where user_id='{user_id}'")
            psql(f"delete from public.employees where user_id='{user_id}'")
            psql(f"delete from public.employers where user_id='{user_id}'")
            psql(f"delete from public.clients where user_id='{user_id}'")
            delete_user(user_id)
        time.sleep(0.2)

    after = baseline()
    record(results, "baseline_users_preserved", before["users"] == after["users"] == "8", f"{before['users']}->{after['users']}")
    record(results, "baseline_google_preserved", before["google"] == after["google"] == "6", f"{before['google']}->{after['google']}")
    record(results, "baseline_pending_devs_preserved", before["pending_public_devs"] == after["pending_public_devs"] == "2", after["pending_public_devs"])
    record(results, "public_employer_still_active", after["public_employer"] == "active", after["public_employer"])
    record(results, "invited_employer_preserved", after["invited_employer"] == "pending_approval", after["invited_employer"])

    failed = [name for name, row in results.items() if not row["ok"]]
    print(json.dumps({"passed": len(results) - len(failed), "total": len(results), "failed": failed, "results": results}, indent=2))
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
