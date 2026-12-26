#!/usr/bin/env python3
"""Genuine authenticated Phase 12C runtime checks on working-local.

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
PASSWORD = "Phase12cTest1"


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


def baseline():
    return {
        "users": psql("select count(*) from auth.users"),
        "google": psql("select count(*) from auth.identities where provider='google'"),
        "audit": psql("select count(*) from public.account_lifecycle_audit"),
        "notices": psql("select count(*) from public.notifications where event_type in ('account.approved','account.rejected')"),
        "outbox": psql("select count(*) from public.email_outbox"),
        "projects": psql("select count(*) from public.projects"),
        "leads": psql("select count(*) from public.leads"),
        "grants": psql("select count(*) from public.access_grants"),
        "p1": psql("select client_user_id from public.projects where id=1"),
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


def main():
    results = {}
    before = baseline()
    marker = "phase12c-http-" + uuid.uuid4().hex[:8]
    created = []
    lead_id = None
    project_ids = []
    try:
        admin_email = f"{marker}-admin@example.invalid"
        client_email = f"{marker}-client@example.invalid"
        other_email = f"{marker}-other@example.invalid"
        developer_email = f"{marker}-developer@example.invalid"
        employer_email = f"{marker}-employer@example.invalid"
        pending_email = f"{marker}-pending@example.invalid"
        inactive_email = f"{marker}-inactive@example.invalid"

        admin_id = create_user(admin_email, PASSWORD)
        created.append(admin_id)
        client_id = create_user(client_email, PASSWORD)
        created.append(client_id)
        other_id = create_user(other_email, PASSWORD)
        created.append(other_id)
        developer_id = create_user(developer_email, PASSWORD)
        created.append(developer_id)
        employer_id = create_user(employer_email, PASSWORD)
        created.append(employer_id)
        pending_id = create_user(pending_email, PASSWORD)
        created.append(pending_id)
        inactive_id = create_user(inactive_email, PASSWORD)
        created.append(inactive_id)

        psql(
            f"""
            insert into public.invite_password_ready (user_id) values
              ('{admin_id}'), ('{client_id}'), ('{other_id}'), ('{developer_id}'),
              ('{employer_id}'), ('{pending_id}'), ('{inactive_id}')
            on conflict (user_id) do nothing;
            update public.profiles set role='admin', status='active' where id='{admin_id}';
            update public.profiles set role='client', status='active' where id='{client_id}';
            update public.profiles set role='client', status='active' where id='{other_id}';
            update public.profiles set role='developer', status='active' where id='{developer_id}';
            update public.profiles set role='employer', status='active' where id='{employer_id}';
            update public.profiles set role='admin', status='pending_approval' where id='{pending_id}';
            update public.profiles set role='admin', status='inactive' where id='{inactive_id}';
            insert into public.clients (user_id, company_name) values
              ('{client_id}', 'Phase 12C HTTP'),
              ('{other_id}', 'Phase 12C Other')
            on conflict do nothing;
            insert into public.employees (user_id, employee_code) values ('{developer_id}', 'P12C-DEV')
            on conflict do nothing;
            insert into public.employers (user_id, company_name) values ('{employer_id}', 'Phase 12C HTTP')
            on conflict do nothing;
            """
        )

        lead_id = psql(
            f"""
            insert into public.leads (name, email, status)
            values ('{marker}-lead', '{client_email}', 'qualified')
            returning id;
            """
        )
        unassigned = psql(
            f"insert into public.projects (lead_id, name, budget, status) values ({lead_id}, '{marker}-unassigned', 1000, 'pending') returning id;"
        )
        same = psql(
            f"insert into public.projects (lead_id, name, budget, status) values ({lead_id}, '{marker}-same', 1000, 'pending') returning id;"
        )
        different = psql(
            f"insert into public.projects (lead_id, name, budget, status, client_user_id) values ({lead_id}, '{marker}-different', 1000, 'pending', '{other_id}') returning id;"
        )
        project_ids = [unassigned, same, different]

        admin_token = sign_in(admin_email, PASSWORD)
        client_token = sign_in(client_email, PASSWORD)
        other_token = sign_in(other_email, PASSWORD)
        developer_token = sign_in(developer_email, PASSWORD)
        employer_token = sign_in(employer_email, PASSWORD)
        pending_token = sign_in(pending_email, PASSWORD)
        inactive_token = sign_in(inactive_email, PASSWORD)
        record(results, "fixture_sessions_created", all([admin_token, client_token, other_token, developer_token, employer_token, pending_token, inactive_token]), "signed in")

        status, body = call(
            "POST",
            f"{API}/functions/v1/create-client",
            user_headers(admin_token),
            {"action": "convert", "leadId": int(lead_id)},
        )
        grants_after_convert = psql(f"select count(*) from public.access_grants where record_id='{unassigned}'")
        lead_client = psql(f"select client_user_id from public.leads where id={lead_id}")
        project_client = psql(f"select coalesce(client_user_id::text,'') from public.projects where id={unassigned}")
        record(
            results,
            "conversion_does_not_grant_project_access",
            status == 200 and isinstance(body, dict) and body.get("linked") is True
            and lead_client == client_id and project_client == "" and grants_after_convert == "0",
            f"status={status} lead={lead_client} project={project_client or 'null'} grants={grants_after_convert}",
        )

        psql(f"update public.projects set client_user_id='{client_id}' where id={same}")
        status, review = rpc(admin_token, "review_converted_lead_projects", {"target_lead_id": int(lead_id)})
        states = sorted({row.get("link_state") for row in (review or []) if isinstance(row, dict)})
        record(
            results,
            "admin_review_classifies_projects",
            status == 200 and states == ["different_client", "same_client", "unassigned"],
            f"status={status} states={states}",
        )

        status, body = rpc(developer_token, "review_converted_lead_projects", {"target_lead_id": int(lead_id)})
        record(results, "developer_review_denied", status in (400, 401, 403), f"status={status}")
        status, body = rpc(pending_token, "review_converted_lead_projects", {"target_lead_id": int(lead_id)})
        record(results, "pending_admin_review_denied", status in (400, 401, 403), f"status={status}")
        status, body = rpc(inactive_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_id,
            "target_project_ids": [int(unassigned)],
        })
        record(results, "inactive_admin_link_denied", status in (400, 401, 403), f"status={status}")

        status, linked = rpc(admin_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_id,
            "target_project_ids": [int(unassigned)],
        })
        grant_count = psql(f"select count(*) from public.access_grants where user_id='{client_id}' and record_id='{unassigned}'")
        record(
            results,
            "admin_confirmed_link_succeeds",
            status == 200 and linked == 1 and psql(f"select client_user_id from public.projects where id={unassigned}") == client_id and grant_count == "1",
            f"status={status} linked={linked} grants={grant_count}",
        )

        status, rows = call("GET", f"{API}/rest/v1/projects?id=eq.{unassigned}&select=id,name", user_headers(client_token))
        record(results, "intended_client_can_read_linked_project", status == 200 and isinstance(rows, list) and len(rows) == 1, f"status={status} rows={rows}")
        status, rows = call("GET", f"{API}/rest/v1/projects?id=eq.{unassigned}&select=id,name", user_headers(other_token))
        record(results, "unrelated_client_cannot_read_linked_project", status == 200 and rows == [], f"status={status} rows={rows}")
        status, rows = call("GET", f"{API}/rest/v1/projects?id=eq.{unassigned}&select=id,name", user_headers(developer_token))
        record(results, "unassigned_developer_cannot_read_linked_project", status == 200 and rows == [], f"status={status} rows={rows}")
        status, rows = call("GET", f"{API}/rest/v1/projects?id=eq.{unassigned}&select=id,name", user_headers(employer_token))
        record(results, "employer_cannot_read_linked_project", status == 200 and rows == [], f"status={status} rows={rows}")
        status, rows = call("GET", f"{API}/rest/v1/projects?id=eq.{unassigned}&select=id,name", user_headers(pending_token))
        record(results, "pending_admin_cannot_read_business_project", status in (200, 401, 403) and (rows == [] or status != 200), f"status={status} rows={rows}")

        status, body = rpc(developer_token, "link_lead_unassigned_projects", {
            "target_lead_id": int(lead_id),
            "expected_client_id": client_id,
            "target_project_ids": [int(unassigned)],
        })
        record(results, "developer_link_denied", status in (400, 401, 403), f"status={status}")
        status, body = rpc(client_token, "create_project_atomic", {
            "project_name": marker + "-client-create",
            "project_lead_id": int(lead_id),
            "project_budget": 1000,
            "project_description": None,
            "project_status": "pending",
            "project_start_date": None,
            "project_deadline": None,
            "project_scope": None,
            "target_client_id": client_id,
            "target_employer_id": None,
        })
        record(results, "client_create_denied", status in (400, 401, 403), f"status={status}")

        status, body = call(
            "PATCH",
            f"{API}/rest/v1/projects?id=eq.{unassigned}",
            user_headers(admin_token),
            {"client_user_id": other_id},
        )
        record(
            results,
            "direct_client_update_denied",
            psql(f"select client_user_id from public.projects where id={unassigned}") == client_id,
            f"status={status}",
        )
        status, body = call(
            "POST",
            f"{API}/rest/v1/projects",
            user_headers(admin_token),
            {"lead_id": int(lead_id), "name": marker + "-direct", "budget": 1000, "status": "pending", "client_user_id": client_id},
        )
        record(
            results,
            "direct_client_insert_denied",
            psql(f"select count(*) from public.projects where name='{marker}-direct'") == "0",
            f"status={status}",
        )

        status, body = call(
            "PATCH",
            f"{API}/rest/v1/leads?id=eq.{lead_id}",
            user_headers(admin_token),
            {"client_user_id": None, "converted_at": None},
        )
        record(
            results,
            "unlink_does_not_revoke_project_access",
            psql(f"select client_user_id from public.projects where id={unassigned}") == client_id
            and psql(f"select count(*) from public.access_grants where record_id='{unassigned}'") == "1",
            f"status={status}",
        )
        record(
            results,
            "different_client_project_unchanged",
            psql(f"select client_user_id from public.projects where id={different}") == other_id,
            psql(f"select client_user_id from public.projects where id={different}"),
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
    record(results, "baseline_projects_preserved", before["projects"] == after["projects"] == "2", f"{before['projects']}->{after['projects']}")
    record(results, "authorized_repair_preserved", after["p1"] == "38766705-2897-452f-8ae0-295ac6214872" and after["grants"] == "1", after["p1"])

    failed = [name for name, row in results.items() if not row["ok"]]
    print(json.dumps({"passed": len(results) - len(failed), "total": len(results), "failed": failed, "results": results}, indent=2))
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
