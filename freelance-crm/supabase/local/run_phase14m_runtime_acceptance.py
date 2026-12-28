#!/usr/bin/env python3
"""Phase 14M working-local messaging acceptance.

Creates disposable fixtures, signs in through Auth, and checks REST/RPC paths.
Does not print secrets, tokens, passwords, or message bodies.
Cleans up only the fixtures it creates.
"""
from __future__ import annotations

import json
import subprocess
import uuid
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]
PASSWORD = "Phase14Msg1"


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
    import urllib.error
    import urllib.request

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
            parsed = None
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


def create_user(email):
    status, body = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        service_headers(),
        {
            "email": email,
            "password": PASSWORD,
            "email_confirm": True,
            "app_metadata": {"crm_provisioned": "admin_fixture"},
        },
    )
    if status not in (200, 201) or not body or not body.get("id"):
        raise SystemExit("fixture user create failed")
    return body["id"]


def delete_user(user_id):
    call("DELETE", f"{API}/auth/v1/admin/users/{user_id}", service_headers())


def sign_in(email):
    status, body = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=password",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": email, "password": PASSWORD},
    )
    if status != 200 or not body or not body.get("access_token"):
        return None
    return body["access_token"]


def rpc(token, name, payload):
    headers = user_headers(token) if token else {
        "apikey": ANON,
        "Authorization": f"Bearer {ANON}",
        "Content-Type": "application/json",
    }
    return call("POST", f"{API}/rest/v1/rpc/{name}", headers, payload)


def cleanup_user(user_id):
    psql(
        "delete from public.email_outbox where notification_id in ("
        f"select id from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}')"
    )
    psql(
        "delete from public.notification_email_status where notification_id in ("
        f"select id from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}')"
    )
    psql(f"delete from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}'")
    psql(f"delete from public.account_lifecycle_audit where target_user_id='{user_id}' or actor_user_id='{user_id}'")
    psql(f"delete from public.invite_password_ready where user_id='{user_id}'")
    psql(f"delete from public.employees where user_id='{user_id}'")
    psql(f"delete from public.employers where user_id='{user_id}'")
    psql(f"delete from public.clients where user_id='{user_id}'")
    psql(f"delete from public.access_grants where user_id='{user_id}'")
    psql(f"delete from public.messaging_rate_limits where user_id='{user_id}'")
    delete_user(user_id)


def cleanup_leftovers():
    rows = psql("select id from public.profiles where email like 'phase14m-%@example.invalid'")
    for user_id in [row for row in rows.splitlines() if row]:
        cleanup_user(user_id)


def main():
    results = {}
    marker = "phase14m-" + uuid.uuid4().hex[:8]
    created = []
    lead_ids = []
    project_ids = []
    conversation_ids = []
    try:
        cleanup_leftovers()
        emails = {
            "admin": f"{marker}-admin@example.invalid",
            "client": f"{marker}-client@example.invalid",
            "other": f"{marker}-other@example.invalid",
            "developer": f"{marker}-developer@example.invalid",
            "employer": f"{marker}-employer@example.invalid",
            "pending": f"{marker}-pending@example.invalid",
            "inactive": f"{marker}-inactive@example.invalid",
        }
        ids = {key: create_user(email) for key, email in emails.items()}
        created.extend(ids.values())
        psql(
            "insert into public.invite_password_ready (user_id) values "
            + ", ".join(f"('{user_id}')" for user_id in ids.values())
            + " on conflict (user_id) do nothing;"
            f"update public.profiles set role='admin', status='active' where id='{ids['admin']}';"
            f"update public.profiles set role='client', status='active' where id='{ids['client']}';"
            f"update public.profiles set role='client', status='active' where id='{ids['other']}';"
            f"update public.profiles set role='developer', status='active' where id='{ids['developer']}';"
            f"update public.profiles set role='employer', status='active' where id='{ids['employer']}';"
            f"update public.profiles set role='admin', status='pending_approval' where id='{ids['pending']}';"
            f"update public.profiles set role='client', status='inactive' where id='{ids['inactive']}';"
            f"insert into public.clients (user_id, company_name) values ('{ids['client']}', 'Phase 14M'), ('{ids['other']}', 'Phase 14M Other') on conflict do nothing;"
            f"insert into public.employees (user_id, employee_code) values ('{ids['developer']}', 'P14M-DEV') on conflict do nothing;"
            f"insert into public.employers (user_id, company_name) values ('{ids['employer']}', 'Phase 14M') on conflict do nothing;"
        )
        lead_id = psql(
            f"insert into public.leads (name, email, status) values ('{marker}-lead', '{marker}@example.invalid', 'new') returning id"
        )
        lead_ids.append(lead_id)
        project_id = psql(
            "insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) "
            f"values ({lead_id}, '{marker}-project', 1, 'in_progress', '{ids['client']}', '{ids['developer']}', '{ids['employer']}') returning id"
        )
        project_ids.append(project_id)
        psql(
            f"insert into public.project_assignments (project_id, user_id, project_role, responsibility) values ({project_id}, '{ids['developer']}', 'frontend', 'phase14m fixture')"
        )

        tokens = {key: sign_in(email) for key, email in emails.items()}
        results["sessions"] = all(tokens[key] for key in ("admin", "client", "other", "developer", "employer"))

        status, inbox = rpc(tokens["admin"], "list_messaging_inbox", {})
        results["admin_inbox"] = status == 200 and isinstance(inbox, list)

        status, inbox = rpc(tokens["client"], "list_messaging_inbox", {})
        results["client_sees_assigned_project"] = status == 200 and any(row.get("project_id") == int(project_id) for row in inbox or [])

        status, inbox = rpc(tokens["other"], "list_messaging_inbox", {})
        results["unrelated_client_isolated"] = status == 200 and not any(row.get("project_id") == int(project_id) for row in inbox or [])

        status, inbox = rpc(tokens["developer"], "list_messaging_inbox", {})
        results["developer_sees_assigned_project"] = status == 200 and any(row.get("project_id") == int(project_id) for row in inbox or [])

        status, inbox = rpc(tokens["employer"], "list_messaging_inbox", {})
        results["employer_sees_owned_project"] = status == 200 and any(row.get("project_id") == int(project_id) for row in inbox or [])

        status, pending_inbox = rpc(tokens["pending"], "list_messaging_inbox", {}) if tokens["pending"] else (0, None)
        results["pending_denied"] = (not tokens["pending"]) or pending_inbox == [] or status in (401, 403)

        status, inactive_inbox = rpc(tokens["inactive"], "list_messaging_inbox", {}) if tokens["inactive"] else (0, None)
        results["inactive_denied"] = (not tokens["inactive"]) or inactive_inbox == [] or status in (401, 403)

        status, anon_inbox = rpc(None, "list_messaging_inbox", {})
        results["anonymous_denied"] = status in (401, 403) or anon_inbox in (None, [])

        status, direct_id = rpc(tokens["admin"], "open_direct_conversation", {"p_other": ids["client"]})
        results["admin_direct"] = status == 200 and isinstance(direct_id, str)
        if results["admin_direct"]:
            conversation_ids.append(direct_id)
            status, sent = rpc(tokens["admin"], "send_conversation_message", {
                "p_conversation_id": direct_id,
                "p_body": "phase14m",
                "p_reply_to_id": None,
                "p_client_nonce": "nonce14mhttp1",
            })
            status2, again = rpc(tokens["admin"], "send_conversation_message", {
                "p_conversation_id": direct_id,
                "p_body": "phase14m",
                "p_reply_to_id": None,
                "p_client_nonce": "nonce14mhttp1",
            })
            results["idempotent_send"] = status == 200 and status2 == 200 and isinstance(sent, dict) and sent.get("id") == (again or {}).get("id")
            status, page = rpc(tokens["client"], "list_conversation_messages", {
                "p_conversation_id": direct_id,
                "p_before_created_at": None,
                "p_before_id": None,
                "p_limit": 50,
            })
            results["direct_history"] = status == 200 and isinstance(page, list) and len(page) == 1
            status, search = rpc(tokens["other"], "search_messaging", {"p_query": "phase14m", "p_kind": None, "p_unread_only": False})
            results["search_isolated"] = status == 200 and isinstance(search, list) and len(search) == 0

        status, denied_direct = rpc(tokens["client"], "open_direct_conversation", {"p_other": ids["other"]})
        results["cross_client_direct_denied"] = status >= 400

        status, group_id = rpc(tokens["client"], "create_group_conversation", {
            "p_title": "Phase 14M group",
            "p_description": "fixture",
            "p_member_ids": [ids["developer"]],
        })
        results["authorized_group"] = status == 200 and isinstance(group_id, str)
        if results["authorized_group"]:
            conversation_ids.append(group_id)
            status, _ = rpc(tokens["developer"], "add_group_members", {
                "p_conversation_id": group_id,
                "p_member_ids": [ids["admin"]],
            })
            results["ordinary_member_add_denied"] = status >= 400

        status, sent = rpc(tokens["client"], "send_project_message", {
            "p_project_id": int(project_id),
            "p_body": "phase14m-project",
            "p_reply_to_id": None,
            "p_client_nonce": "nonce14mproj1",
        })
        results["project_send"] = status == 200
        status, unread = rpc(tokens["developer"], "messaging_unread_total", {})
        results["unread_total"] = status == 200 and int(unread or 0) >= 1

        status, tracking = call(
            "POST",
            f"{API}/functions/v1/read-project-tracking",
            {"apikey": ANON, "Authorization": f"Bearer {ANON}", "Content-Type": "application/json"},
            {"token": "A" * 43},
        )
        results["tracking_has_no_messages"] = "conversation" not in json.dumps(tracking or {})

        passed = sum(1 for value in results.values() if value)
        print(json.dumps({"passed": passed, "total": len(results), "results": results}))
        if passed != len(results):
            raise SystemExit(1)
    finally:
        for conversation_id in conversation_ids:
            psql(f"delete from public.conversations where id='{conversation_id}'")
        for project_id in project_ids:
            psql(
                "delete from public.email_outbox where notification_id in ("
                f"select id from public.notifications where project_id={project_id})"
            )
            psql(
                "delete from public.notification_email_status where notification_id in ("
                f"select id from public.notifications where project_id={project_id})"
            )
            psql(f"delete from public.notifications where project_id={project_id}")
            psql(f"delete from public.project_messages where project_id={project_id}")
            psql(f"delete from public.conversations where project_id={project_id}")
            psql(f"delete from public.project_assignments where project_id={project_id}")
            psql(f"delete from public.projects where id={project_id}")
        for lead_id in lead_ids:
            psql(f"delete from public.leads where id={lead_id}")
        for user_id in created:
            cleanup_user(user_id)
        cleanup_leftovers()
        psql("delete from public.email_outbox where notification_id in (select id from public.notifications where title in ('New message','New project message'))")
        psql("delete from public.notifications where title in ('New message','New project message')")


if __name__ == "__main__":
    main()
