#!/usr/bin/env python3
"""Genuine authenticated Phase 12C.1 confirmation checks on working-local.

Creates disposable fixtures, signs in through Auth, and calls REST/RPC paths.
Does not print secrets, tokens, or passwords. Cleans up only the fixtures it creates.
"""
from __future__ import annotations

import json
import subprocess
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]
PASSWORD = "Phase12c1Test1"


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
        "Prefer": "return=representation",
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
    return call("POST", f"{API}/rest/v1/rpc/{name}", user_headers(token), payload)


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


def error_text(body):
    if isinstance(body, dict):
        return str(body.get("message") or body.get("error") or body.get("hint") or body)
    return str(body)


def baseline():
    return {
        "users": psql("select count(*) from auth.users"),
        "google": psql("select count(*) from auth.identities where provider='google'"),
        "audit": psql("select count(*) from public.account_lifecycle_audit"),
        "notices": psql("select count(*) from public.notifications where event_type in ('account.approved','account.rejected')"),
        "notifications": psql("select count(*) from public.notifications"),
        "outbox": psql("select count(*) from public.email_outbox"),
        "projects": psql("select count(*) from public.projects"),
        "leads": psql("select count(*) from public.leads"),
        "grants": psql("select count(*) from public.access_grants"),
        "p1": psql("select client_user_id from public.projects where id=1"),
        "p2": psql("select coalesce((select user_id::text from public.project_assignments where project_id=2 limit 1),'')"),
    }


def cleanup_user(user_id):
    psql(f"delete from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}'")
    psql(f"delete from public.account_lifecycle_audit where target_user_id='{user_id}' or actor_user_id='{user_id}'")
    psql(f"delete from public.registration_setup_state where user_id='{user_id}'")
    psql(f"delete from public.invite_password_ready where user_id='{user_id}'")
    psql(f"delete from public.employees where user_id='{user_id}'")
    psql(f"delete from public.employers where user_id='{user_id}'")
    psql(f"delete from public.clients where user_id='{user_id}'")
    psql(f"delete from public.access_grants where user_id='{user_id}'")
    delete_user(user_id)


def convert(token, lead_id):
    return call(
        "POST",
        f"{API}/functions/v1/create-client",
        user_headers(token),
        {"action": "convert", "leadId": int(lead_id)},
    )


def main():
    results = {}
    before = baseline()
    marker = "phase12c1-http-" + uuid.uuid4().hex[:8]
    created = []
    lead_id = None
    project_ids = []
    try:
        admin_email = f"{marker}-admin@example.invalid"
        client_a_email = f"{marker}-client-a@example.invalid"
        client_b_email = f"{marker}-client-b@example.invalid"

        admin_id = create_user(admin_email, PASSWORD)
        created.append(admin_id)
        client_a = create_user(client_a_email, PASSWORD)
        created.append(client_a)
        client_b = create_user(client_b_email, PASSWORD)
        created.append(client_b)

        psql(
            f"""
            insert into public.invite_password_ready (user_id) values
              ('{admin_id}'), ('{client_a}'), ('{client_b}')
            on conflict (user_id) do nothing;
            update public.profiles set role='admin', status='active' where id='{admin_id}';
            update public.profiles set role='client', status='active' where id='{client_a}';
            update public.profiles set role='client', status='active' where id='{client_b}';
            insert into public.clients (user_id, company_name) values
              ('{client_a}', 'Phase 12C.1 Client A'),
              ('{client_b}', 'Phase 12C.1 Client B')
            on conflict do nothing;
            """
        )

        lead_id = psql(
            f"""
            insert into public.leads (name, email, status)
            values ('{marker}-lead', '{client_a_email}', 'qualified')
            returning id;
            """
        )
        unassigned = psql(
            f"insert into public.projects (lead_id, name, budget, status) values ({lead_id}, '{marker}-unassigned', 1000, 'pending') returning id;"
        )
        eligibility = psql(
            f"insert into public.projects (lead_id, name, budget, status) values ({lead_id}, '{marker}-eligibility', 1000, 'pending') returning id;"
        )
        project_ids = [unassigned, eligibility]

        admin_token = sign_in(admin_email, PASSWORD)
        record(results, "fixture_admin_session", bool(admin_token), "signed in")

        status, body = convert(admin_token, lead_id)
        record(
            results,
            "lead_converted_to_client_a",
            status == 200 and psql(f"select client_user_id from public.leads where id={lead_id}") == client_a,
            f"status={status}",
        )

        status, linked = rpc(admin_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_a,
            "target_project_ids": [int(unassigned)],
        })
        grant_a = psql(f"select count(*) from public.access_grants where user_id='{client_a}' and record_id='{unassigned}'")
        record(
            results,
            "normal_confirmed_link_succeeds",
            status == 200 and linked == 1
            and psql(f"select client_user_id from public.projects where id={unassigned}") == client_a
            and grant_a == "1",
            f"status={status} linked={linked} grants={grant_a}",
        )

        status, body = rpc(admin_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_a,
            "target_project_ids": [int(unassigned)],
        })
        record(
            results,
            "duplicate_link_rejected",
            status in (400, 409) and psql(f"select count(*) from public.access_grants where record_id='{unassigned}'") == "1",
            f"status={status} grants={psql(f'select count(*) from public.access_grants where record_id={unassigned!r}')}",
        )

        stale_project = psql(
            f"insert into public.projects (lead_id, name, budget, status) values ({lead_id}, '{marker}-stale', 1000, 'pending') returning id;"
        )
        project_ids.append(stale_project)
        record(
            results,
            "fresh_unassigned_project_for_stale_retry",
            psql(f"select coalesce(client_user_id::text,'') from public.projects where id={stale_project}") == "",
            f"project={stale_project}",
        )

        status, body = call(
            "PATCH",
            f"{API}/rest/v1/leads?id=eq.{lead_id}",
            user_headers(admin_token),
            {"client_user_id": None, "converted_at": None, "email": client_b_email},
        )
        status_convert, body_convert = convert(admin_token, lead_id)
        record(
            results,
            "lead_reconverted_to_client_b",
            status_convert == 200 and psql(f"select client_user_id from public.leads where id={lead_id}") == client_b,
            f"unlink={status} convert={status_convert}",
        )

        status, body = rpc(admin_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_a,
            "target_project_ids": [int(stale_project)],
        })
        project_client = psql(f"select coalesce(client_user_id::text,'') from public.projects where id={stale_project}")
        grants_a = psql(f"select count(*) from public.access_grants where user_id='{client_a}' and record_id='{stale_project}'")
        grants_b = psql(f"select count(*) from public.access_grants where user_id='{client_b}' and record_id='{stale_project}'")
        record(
            results,
            "stale_client_a_confirmation_rejected",
            status in (400, 409)
            and "association has changed" in error_text(body).lower()
            and project_client == ""
            and grants_a == "0"
            and grants_b == "0",
            f"status={status} project={project_client or 'null'} grants_a={grants_a} grants_b={grants_b}",
        )

        status, linked = rpc(admin_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_b,
            "target_project_ids": [int(stale_project)],
        })
        grant_b = psql(f"select count(*) from public.access_grants where user_id='{client_b}' and record_id='{stale_project}'")
        record(
            results,
            "new_client_b_confirmation_succeeds",
            status == 200 and linked == 1
            and psql(f"select client_user_id from public.projects where id={stale_project}") == client_b
            and grant_b == "1",
            f"status={status} linked={linked} grants={grant_b}",
        )

        status, body = rpc(admin_token, "reassign_project_client_expected", {
            "target_project_id": str(eligibility),
            "expected_client_id": None,
            "target_client_id": client_a,
        })
        status_link, body_link = rpc(admin_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_b,
            "target_project_ids": [int(eligibility)],
        })
        record(
            results,
            "stale_eligibility_rejected",
            status in (200, 204)
            and status_link in (400, 409)
            and psql(f"select client_user_id from public.projects where id={eligibility}") == client_a
            and psql(f"select count(*) from public.access_grants where user_id='{client_b}' and record_id='{eligibility}'") == "0",
            f"assign={status} link={status_link}",
        )
    finally:
        if project_ids:
            ids = ",".join(project_ids)
            quoted = ",".join("'" + pid + "'" for pid in project_ids)
            psql(f"delete from public.access_grants where record_id in ({quoted})")
            psql(f"delete from public.projects where id in ({ids})")
        if lead_id:
            psql(f"delete from public.leads where id={lead_id}")
        psql(f"delete from public.projects where name like '{marker}%'")
        for user_id in created:
            cleanup_user(user_id)
        time.sleep(0.2)

    after = baseline()
    record(results, "baseline_users_preserved", before["users"] == after["users"] == "8", f"{before['users']}->{after['users']}")
    record(results, "baseline_google_preserved", before["google"] == after["google"] == "6", f"{before['google']}->{after['google']}")
    record(results, "baseline_audit_preserved", before["audit"] == after["audit"] == "0", f"{before['audit']}->{after['audit']}")
    record(results, "baseline_notices_preserved", before["notices"] == after["notices"] == "0", f"{before['notices']}->{after['notices']}")
    record(results, "baseline_notifications_preserved", before["notifications"] == after["notifications"] == "2", f"{before['notifications']}->{after['notifications']}")
    record(results, "baseline_outbox_preserved", before["outbox"] == after["outbox"] == "2", f"{before['outbox']}->{after['outbox']}")
    record(results, "baseline_projects_preserved", before["projects"] == after["projects"] == "2", f"{before['projects']}->{after['projects']}")
    record(results, "authorized_repair_preserved", after["p1"] == "38766705-2897-452f-8ae0-295ac6214872" and after["grants"] == "1", after["p1"])
    record(results, "project2_assignment_preserved", after["p2"] == "2961ec50-09c4-40a4-874a-e53a354d2dc4", after["p2"])

    failed = [name for name, row in results.items() if not row["ok"]]
    print(json.dumps({"passed": len(results) - len(failed), "total": len(results), "failed": failed, "results": results}, indent=2))
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
