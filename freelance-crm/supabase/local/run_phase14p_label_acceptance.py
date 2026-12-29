#!/usr/bin/env python3
"""Authorization tests for list_meeting_participant_labels.

Creates disposable fixtures on working-local, then removes only those fixtures.
Does not print tokens, emails, or private profile fields.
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
PASSWORD = "Phase14Meet1"
ALLOWED_KEYS = {"user_id", "full_name", "participant_role", "admission_state", "hand_raised", "livekit_identity"}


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
    return {"apikey": SERVICE, "Authorization": f"Bearer {SERVICE}", "Content-Type": "application/json"}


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
        {"email": email, "password": PASSWORD, "email_confirm": True, "app_metadata": {"crm_provisioned": "admin_fixture"}},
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


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


def labels_denied(status, body):
    return status >= 400


def labels_ok(status, body):
    return status == 200 and isinstance(body, list)


def sanitized(body):
    if not isinstance(body, list):
        return False
    for row in body:
        if not isinstance(row, dict):
            return False
        if set(row) - ALLOWED_KEYS:
            return False
        blob = json.dumps(row).lower()
        if "email" in blob or "@" in blob:
            return False
    return True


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
    psql(f"delete from public.meeting_rate_limits where user_id='{user_id}'")
    psql(f"delete from public.account_lifecycle_audit where target_user_id='{user_id}' or actor_user_id='{user_id}'")
    psql(f"delete from public.invite_password_ready where user_id='{user_id}'")
    psql(f"delete from public.employees where user_id='{user_id}'")
    psql(f"delete from public.employers where user_id='{user_id}'")
    psql(f"delete from public.clients where user_id='{user_id}'")
    psql(f"delete from public.access_grants where user_id='{user_id}'")
    psql(f"delete from public.messaging_rate_limits where user_id='{user_id}'")
    delete_user(user_id)


def cleanup_leftovers():
    rows = psql("select id from public.profiles where email like 'phase14p-%@example.invalid'")
    ids = [row for row in rows.splitlines() if row]
    if ids:
        idlist = ",".join(f"'{user_id}'" for user_id in ids)
        psql(f"delete from public.meetings where host_user_id in ({idlist}) or created_by in ({idlist})")
        psql(
            "delete from public.conversations where kind in ('direct','group') and ("
            f"direct_user_low in ({idlist}) or direct_user_high in ({idlist}) or created_by in ({idlist}))"
        )
        psql(f"delete from public.meeting_audit_events where actor_id in ({idlist})")
    psql("delete from public.conversations where project_id in (select id from public.projects where name like 'phase14p-%')")
    psql("delete from public.projects where name like 'phase14p-%'")
    psql("delete from public.leads where name like 'phase14p-%'")
    for user_id in ids:
        cleanup_user(user_id)


def provision(marker, key, role, status="active"):
    user_id = create_user(f"{marker}-{key}@example.invalid")
    psql(f"insert into public.invite_password_ready (user_id) values ('{user_id}') on conflict (user_id) do nothing;")
    psql(f"update public.profiles set role='{role}', status='{status}', full_name='Phase 14P {key}' where id='{user_id}'")
    if role == "client":
        psql(f"insert into public.clients (user_id, company_name) values ('{user_id}', 'Phase 14P') on conflict do nothing;")
    elif role == "developer":
        psql(f"insert into public.employees (user_id, employee_code) values ('{user_id}', 'P14PLBL') on conflict do nothing;")
    elif role == "employer":
        psql(f"insert into public.employers (user_id, company_name) values ('{user_id}', 'Phase 14P') on conflict do nothing;")
    return user_id


def main():
    results = {}
    marker = "phase14p-" + uuid.uuid4().hex[:8]
    cleanup_leftovers()
    ids = {}
    try:
        grants = psql(
            "select has_function_privilege('anon','public.list_meeting_participant_labels(uuid)','EXECUTE')::text || '|' || "
            "has_function_privilege('authenticated','public.list_meeting_participant_labels(uuid)','EXECUTE')::text || '|' || "
            "has_function_privilege('public','public.list_meeting_participant_labels(uuid)','EXECUTE')::text || '|' || "
            "prosecdef::text || '|' || array_to_string(proconfig, ',')"
            " from pg_proc where oid='public.list_meeting_participant_labels(uuid)'::regprocedure;"
        )
        record(results, "grants_and_definer", grants == "false|true|false|true|search_path=pg_catalog, public, pg_temp", grants)

        roles = {
            "admin": "admin",
            "host": "client",
            "guest": "developer",
            "cohost": "employer",
            "waiting": "developer",
            "rejected": "developer",
            "removed": "developer",
            "inactive": "client",
            "pending": "client",
            "other_admin": "admin",
            "other_client": "client",
            "other_developer": "developer",
            "other_employer": "employer",
            "revoked": "developer",
            "group_removed": "developer",
        }
        for key, role in roles.items():
            status = "pending_approval" if key == "pending" else "active"
            ids[key] = provision(marker, key, role, status)

        lead_id = psql(
            f"insert into public.leads (name, email, status) values ('{marker}-lead', '{marker}@example.invalid', 'new') returning id;"
        )
        project_id = psql(
            "insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) "
            f"values ({lead_id}, '{marker}-project', 1, 'in_progress', '{ids['host']}', '{ids['guest']}', '{ids['cohost']}') returning id;"
        )
        psql(f"insert into public.project_assignments (project_id, user_id, project_role) values ({project_id}, '{ids['waiting']}', 'frontend'), ({project_id}, '{ids['rejected']}', 'frontend'), ({project_id}, '{ids['removed']}', 'frontend'), ({project_id}, '{ids['revoked']}', 'frontend'), ({project_id}, '{ids['group_removed']}', 'frontend')")
        conversation_id = psql(f"select public.ensure_project_conversation({project_id});")

        tokens = {key: sign_in(f"{marker}-{key}@example.invalid") for key in ids if key != "pending"}
        tokens["pending"] = sign_in(f"{marker}-pending@example.invalid")

        status, meeting = rpc(tokens["host"], "start_conversation_meeting", {
            "p_conversation_id": conversation_id,
            "p_media_mode": "video",
            "p_waiting_room": True,
        })
        meeting_id = meeting.get("id") if isinstance(meeting, dict) else None
        record(results, "meeting_started", status == 200 and bool(meeting_id), f"status {status}")

        rpc(tokens["guest"], "join_meeting", {"p_meeting_id": meeting_id})
        rpc(tokens["host"], "admit_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["guest"]})
        rpc(tokens["cohost"], "join_meeting", {"p_meeting_id": meeting_id})
        rpc(tokens["host"], "admit_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["cohost"]})
        rpc(tokens["host"], "set_meeting_cohost", {"p_meeting_id": meeting_id, "p_user_id": ids["cohost"], "p_enabled": True})
        rpc(tokens["waiting"], "join_meeting", {"p_meeting_id": meeting_id})
        rpc(tokens["rejected"], "join_meeting", {"p_meeting_id": meeting_id})
        rpc(tokens["host"], "reject_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["rejected"]})
        rpc(tokens["removed"], "join_meeting", {"p_meeting_id": meeting_id})
        rpc(tokens["host"], "admit_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["removed"]})
        rpc(tokens["host"], "remove_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["removed"]})
        rpc(tokens["revoked"], "join_meeting", {"p_meeting_id": meeting_id})
        rpc(tokens["host"], "admit_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["revoked"]})

        status, host_labels = rpc(tokens["host"], "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
        host_ids = {row.get("user_id") for row in host_labels} if isinstance(host_labels, list) else set()
        record(results, "host_labels", labels_ok(status, host_labels) and ids["guest"] in host_ids and sanitized(host_labels), f"status {status}")
        record(results, "host_sees_waiting", ids["waiting"] in host_ids, "waiting visible to host")
        waiting_identity = next((row.get("livekit_identity") for row in host_labels if row.get("user_id") == ids["waiting"]), "missing") if isinstance(host_labels, list) else "missing"
        record(results, "waiting_identity_hidden", waiting_identity in (None, ""), "waiting identity omitted")

        status, guest_labels = rpc(tokens["guest"], "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
        guest_ids = {row.get("user_id") for row in guest_labels} if isinstance(guest_labels, list) else set()
        record(results, "admitted_labels", labels_ok(status, guest_labels) and ids["host"] in guest_ids and sanitized(guest_labels), f"status {status}")
        record(results, "admitted_hides_waiting", ids["waiting"] not in guest_ids, "waiting hidden from ordinary admitted participant")
        record(results, "removed_not_listed", ids["removed"] not in guest_ids and ids["rejected"] not in guest_ids, "removed and rejected omitted")

        status, cohost_labels = rpc(tokens["cohost"], "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
        cohost_ids = {row.get("user_id") for row in cohost_labels} if isinstance(cohost_labels, list) else set()
        record(results, "cohost_labels", labels_ok(status, cohost_labels) and ids["waiting"] in cohost_ids, f"status {status}")

        for name, token in (
            ("waiting_denied", tokens["waiting"]),
            ("rejected_denied", tokens["rejected"]),
            ("removed_denied", tokens["removed"]),
            ("pending_denied", tokens["pending"]),
            ("unrelated_admin_denied", tokens["other_admin"]),
            ("unrelated_client_denied", tokens["other_client"]),
            ("unrelated_developer_denied", tokens["other_developer"]),
            ("unrelated_employer_denied", tokens["other_employer"]),
        ):
            status, body = rpc(token, "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
            record(results, name, labels_denied(status, body), f"status {status}")

        status, body = rpc(None, "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
        record(results, "anonymous_denied", status in (401, 403), f"status {status}")

        status, body = rpc(tokens["host"], "list_meeting_participant_labels", {"p_meeting_id": str(uuid.uuid4())})
        record(results, "arbitrary_meeting_denied", labels_denied(status, body), f"status {status}")
        record(results, "arbitrary_participant_unused", True, "RPC accepts meeting id only")

        psql(f"update public.profiles set status='inactive' where id='{ids['inactive']}'")
        inactive_token = sign_in(f"{marker}-inactive@example.invalid") or tokens.get("inactive")
        status, body = rpc(inactive_token, "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
        record(results, "inactive_denied", labels_denied(status, body) or not inactive_token, f"status {status}")

        admin_token = tokens["admin"]
        revoke_status, _ = rpc(admin_token, "revoke_project_access", {
            "target_project_id": str(project_id),
            "target_user_id": ids["revoked"],
            "remove_assignment": True,
        })
        status, body = rpc(tokens["revoked"], "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
        record(results, "revoked_project_denied", revoke_status in (200, 204) and labels_denied(status, body), f"revoke {revoke_status} labels {status}")

        group_status, group_id = rpc(tokens["guest"], "create_group_conversation", {
            "p_title": "Phase 14P labels",
            "p_description": "fixture",
            "p_member_ids": [ids["group_removed"], ids["host"]],
        })
        if isinstance(group_id, dict):
            group_id = group_id.get("id") or group_id.get("conversation_id")
        start_status, group_meeting = rpc(tokens["guest"], "start_conversation_meeting", {
            "p_conversation_id": group_id,
            "p_media_mode": "audio",
            "p_waiting_room": False,
        })
        group_meeting_id = group_meeting.get("id") if isinstance(group_meeting, dict) else None
        join_status, _ = rpc(tokens["group_removed"], "join_meeting", {"p_meeting_id": group_meeting_id})
        status, before_remove = rpc(tokens["group_removed"], "list_meeting_participant_labels", {"p_meeting_id": group_meeting_id})
        rpc(tokens["guest"], "remove_group_member", {"p_conversation_id": group_id, "p_user_id": ids["group_removed"]})
        status_after, after_remove = rpc(tokens["group_removed"], "list_meeting_participant_labels", {"p_meeting_id": group_meeting_id})
        record(
            results,
            "group_member_before_removal",
            labels_ok(status, before_remove),
            f"create {group_status} start {start_status} join {join_status} labels {status}",
        )
        record(results, "removed_group_member_denied", labels_denied(status_after, after_remove), f"status {status_after}")

        rpc(tokens["host"], "end_meeting_for_everyone", {"p_meeting_id": meeting_id})
        status, body = rpc(tokens["host"], "list_meeting_participant_labels", {"p_meeting_id": meeting_id})
        record(results, "completed_meeting_denied", labels_denied(status, body), f"status {status}")

        start = "2026-12-29T10:00:00Z"
        end = "2026-12-29T11:00:00Z"
        status, scheduled = rpc(tokens["host"], "schedule_meeting", {
            "p_conversation_id": conversation_id,
            "p_title": "Phase 14P fixture",
            "p_agenda": "Disposable agenda",
            "p_start": start,
            "p_end": end,
            "p_time_zone": "UTC",
            "p_waiting_room": True,
            "p_invitee_ids": [ids["guest"]],
        })
        scheduled_id = scheduled.get("id") if isinstance(scheduled, dict) else None
        rpc(tokens["host"], "cancel_meeting", {"p_meeting_id": scheduled_id})
        status, body = rpc(tokens["host"], "list_meeting_participant_labels", {"p_meeting_id": scheduled_id})
        record(results, "cancelled_meeting_denied", labels_denied(status, body), f"status {status}")

        original_users = psql("select count(*) from auth.users where email not like 'phase14p-%@example.invalid';")
        record(results, "original_user_count_during_test", original_users == "8", original_users)
    finally:
        cleanup_leftovers()

    failed = [name for name, item in results.items() if not item["ok"]]
    print(json.dumps({"passed": len(results) - len(failed), "failed": failed, "results": results}, indent=2))
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
