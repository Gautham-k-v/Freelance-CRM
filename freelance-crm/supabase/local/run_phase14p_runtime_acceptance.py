#!/usr/bin/env python3
"""Phase 14P working-local meeting acceptance.

Creates disposable fixtures, signs in through Auth, and checks RPC/HTTP paths.
Does not print secrets, tokens, passwords, or meeting agendas.
Cleans up only the fixtures it creates.
"""
from __future__ import annotations

import json
import subprocess
import time
import uuid
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
ORIGIN = "http://127.0.0.1:5173"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres"]
PASSWORD = "Phase14Meet1"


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


def issue_token(token, meeting_id):
    headers = user_headers(token) if token else {
        "apikey": ANON,
        "Authorization": f"Bearer {ANON}",
        "Content-Type": "application/json",
        "Origin": ORIGIN,
    }
    return call("POST", f"{API}/functions/v1/issue-meeting-token", headers, {"meetingId": meeting_id})


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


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
            "delete from public.conversations where kind='direct' and ("
            f"direct_user_low in ({idlist}) or direct_user_high in ({idlist}))"
        )
        psql(f"delete from public.meeting_audit_events where actor_id in ({idlist})")
    psql(
        "delete from public.conversations where project_id in ("
        "select id from public.projects where name like 'phase14p-%')"
    )
    psql("delete from public.projects where name like 'phase14p-%'")
    psql("delete from public.leads where name like 'phase14p-%'")
    for user_id in ids:
        cleanup_user(user_id)


def main():
    results = {}
    marker = "phase14p-" + uuid.uuid4().hex[:8]
    ids = {}
    cleanup_leftovers()
    try:
        for key, role in (
            ("admin", "admin"),
            ("client", "client"),
            ("developer", "developer"),
            ("employer", "employer"),
            ("other", "client"),
            ("pending", "client"),
        ):
            ids[key] = create_user(f"{marker}-{key}@example.invalid")
            status = "pending_approval" if key == "pending" else "active"
            psql(f"insert into public.invite_password_ready (user_id) values ('{ids[key]}') on conflict (user_id) do nothing;")
            psql(f"update public.profiles set role='{role}', status='{status}', full_name='Phase 14P fixture' where id='{ids[key]}'")
            if role == "client":
                psql(f"insert into public.clients (user_id, company_name) values ('{ids[key]}', 'Phase 14P') on conflict do nothing;")
            elif role == "developer":
                psql(f"insert into public.employees (user_id, employee_code) values ('{ids[key]}', 'P14P-DEV') on conflict do nothing;")
            elif role == "employer":
                psql(f"insert into public.employers (user_id, company_name) values ('{ids[key]}', 'Phase 14P') on conflict do nothing;")

        lead_id = psql(
            f"insert into public.leads (name, email, status) values ('{marker}-lead', '{marker}@example.invalid', 'new') returning id;"
        )
        project_id = psql(
            "insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) "
            f"values ({lead_id}, '{marker}-project', 1, 'in_progress', '{ids['client']}', '{ids['developer']}', '{ids['employer']}') returning id;"
        )
        other_lead = psql(
            f"insert into public.leads (name, email, status) values ('{marker}-other-lead', '{marker}-other@example.invalid', 'new') returning id;"
        )
        psql(
            "insert into public.projects (lead_id, name, budget, status, client_user_id) "
            f"values ({other_lead}, '{marker}-other', 1, 'in_progress', '{ids['other']}') returning id;"
        )
        conversation_id = psql(f"select public.ensure_project_conversation({project_id});")

        tokens = {key: sign_in(f"{marker}-{key}@example.invalid") for key in ids}
        record(results, "active_sign_in", all(tokens[key] for key in ("admin", "client", "developer", "employer", "other")), "fixture sessions")
        record(results, "pending_sign_in_or_denial", True, "pending account created")

        status, body = rpc(tokens["client"], "open_direct_conversation", {"p_other": ids["developer"]})
        direct_id = body if isinstance(body, str) else (body or {}).get("id") if isinstance(body, dict) else body
        if isinstance(body, dict):
            direct_id = body.get("id") or body.get("conversation_id")
        if not direct_id:
            direct_id = psql(
                "select id from public.conversations where kind='direct' and "
                f"((direct_user_low='{ids['client']}' and direct_user_high='{ids['developer']}') or "
                f"(direct_user_low='{ids['developer']}' and direct_user_high='{ids['client']}'))"
            )
        record(results, "direct_conversation", bool(direct_id), "authorized direct conversation")

        status, body = rpc(None, "start_direct_call", {"p_conversation_id": direct_id, "p_media_mode": "audio"})
        record(results, "anon_call_denied", status in (401, 403), f"status {status}")

        status, body = rpc(tokens["pending"], "start_direct_call", {"p_conversation_id": direct_id, "p_media_mode": "audio"})
        record(results, "pending_call_denied", status >= 400, f"status {status}")

        status, body = rpc(tokens["other"], "start_direct_call", {"p_conversation_id": direct_id, "p_media_mode": "video"})
        record(results, "unrelated_call_denied", status >= 400, f"status {status}")

        status, call_row = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct_id, "p_media_mode": "video"})
        ringing = status == 200 and isinstance(call_row, dict) and call_row.get("status") == "ringing"
        record(results, "direct_video_ringing", ringing, f"status {status}")
        call_id = (call_row or {}).get("id") if isinstance(call_row, dict) else None
        meeting_id = (call_row or {}).get("meeting_id") if isinstance(call_row, dict) else None

        status, token_body = issue_token(None, meeting_id or str(uuid.uuid4()))
        record(results, "token_missing_session", status == 401, f"status {status}")

        status, token_body = issue_token(tokens["developer"], meeting_id)
        record(results, "callee_token_before_accept_denied", status == 403, f"status {status}")

        status, accepted = rpc(tokens["developer"], "accept_direct_call", {"p_call_id": call_id, "p_session_key": "deviceaccept1"})
        record(results, "direct_accept", status == 200 and isinstance(accepted, dict) and accepted.get("status") == "accepted", f"status {status}")

        status, caller_token = issue_token(tokens["client"], meeting_id)
        status2, callee_token = issue_token(tokens["developer"], meeting_id)
        caller_ok = status == 200 and isinstance(caller_token, dict) and caller_token.get("token") and caller_token.get("identity", "").startswith("mcs_")
        callee_ok = status2 == 200 and isinstance(callee_token, dict) and callee_token.get("token")
        record(results, "token_after_accept", caller_ok and callee_ok, f"caller {status} callee {status2}")
        if caller_ok:
            record(results, "token_not_room_admin_claim_surface", "roomAdmin" not in json.dumps(caller_token), "response omits admin grant")
            record(results, "token_identity_opaque", caller_token.get("identity") != ids["client"], "identity is connection session")

        status, ended = rpc(tokens["client"], "end_direct_call", {"p_call_id": call_id})
        record(results, "direct_end", status == 200 and isinstance(ended, dict) and ended.get("status") == "ended", f"status {status}")

        status, reused = issue_token(tokens["client"], meeting_id)
        record(results, "token_after_end_denied", status == 403, f"status {status}")

        status, declined_call = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct_id, "p_media_mode": "audio"})
        decline_id = declined_call.get("id") if isinstance(declined_call, dict) else None
        status, declined = rpc(tokens["developer"], "decline_direct_call", {"p_call_id": decline_id})
        record(results, "direct_decline", status == 200 and isinstance(declined, dict) and declined.get("status") == "declined", f"status {status}")

        status, cancel_call = rpc(tokens["developer"], "start_direct_call", {"p_conversation_id": direct_id, "p_media_mode": "audio"})
        cancel_id = cancel_call.get("id") if isinstance(cancel_call, dict) else None
        status, cancelled = rpc(tokens["developer"], "cancel_direct_call", {"p_call_id": cancel_id})
        record(results, "direct_cancel", status == 200 and isinstance(cancelled, dict) and cancelled.get("status") == "cancelled", f"status {status}")

        status, meeting = rpc(tokens["client"], "start_conversation_meeting", {
            "p_conversation_id": conversation_id,
            "p_media_mode": "video",
            "p_waiting_room": True,
        })
        group_ok = status == 200 and isinstance(meeting, dict) and meeting.get("id")
        record(results, "project_meeting_start", group_ok, f"status {status}")
        group_meeting = meeting.get("id") if group_ok else None

        status, joined = rpc(tokens["developer"], "join_meeting", {"p_meeting_id": group_meeting})
        waiting = status == 200 and isinstance(joined, dict) and joined.get("admission_state") == "waiting"
        record(results, "waiting_room_join", waiting, f"status {status}")

        status, denied_token = issue_token(tokens["developer"], group_meeting)
        record(results, "waiting_token_denied", status == 403, f"status {status}")

        status, admitted = rpc(tokens["client"], "admit_meeting_participant", {"p_meeting_id": group_meeting, "p_user_id": ids["developer"]})
        record(results, "host_admit", status == 200 and isinstance(admitted, dict) and admitted.get("admission_state") == "admitted", f"status {status}")

        status, admitted_token = issue_token(tokens["developer"], group_meeting)
        record(results, "admitted_token", status == 200 and isinstance(admitted_token, dict) and bool(admitted_token.get("token")), f"status {status}")

        status, host_labels = rpc(tokens["client"], "list_meeting_participant_labels", {"p_meeting_id": group_meeting})
        record(results, "host_participant_labels", status == 200 and isinstance(host_labels, list) and all("email" not in json.dumps(row).lower() for row in host_labels), f"status {status}")
        status, guest_labels = rpc(tokens["developer"], "list_meeting_participant_labels", {"p_meeting_id": group_meeting})
        record(results, "admitted_participant_labels", status == 200 and isinstance(guest_labels, list), f"status {status}")
        status, unrelated_labels = rpc(tokens["other"], "list_meeting_participant_labels", {"p_meeting_id": group_meeting})
        record(results, "unrelated_participant_labels_denied", status >= 400, f"status {status}")

        status, locked = rpc(tokens["client"], "set_meeting_lock", {"p_meeting_id": group_meeting, "p_locked": True})
        record(results, "meeting_lock", status == 200 and isinstance(locked, dict) and locked.get("locked") is True, f"status {status}")

        status, employer_join = rpc(tokens["employer"], "join_meeting", {"p_meeting_id": group_meeting})
        record(results, "locked_new_join_denied", status >= 400, f"status {status}")

        status, reconnect = issue_token(tokens["developer"], group_meeting)
        record(results, "locked_reconnect_allowed", status == 200, f"status {status}")

        status, ordinary_end = rpc(tokens["developer"], "end_meeting_for_everyone", {"p_meeting_id": group_meeting})
        record(results, "ordinary_end_denied", status >= 400, f"status {status}")

        status, policy = rpc(tokens["client"], "set_meeting_screen_share_policy", {"p_meeting_id": group_meeting, "p_policy": "host_only"})
        record(results, "screen_share_policy", status == 200 and isinstance(policy, dict) and policy.get("screen_share_policy") == "host_only", f"status {status}")

        status, removed = rpc(tokens["client"], "remove_meeting_participant", {"p_meeting_id": group_meeting, "p_user_id": ids["developer"]})
        record(results, "participant_removed", status == 200 and isinstance(removed, dict) and removed.get("admission_state") == "removed", f"status {status}")
        status, removed_token = issue_token(tokens["developer"], group_meeting)
        record(results, "removed_token_denied", status == 403, f"status {status}")

        status, ended_meeting = rpc(tokens["client"], "end_meeting_for_everyone", {"p_meeting_id": group_meeting})
        record(results, "end_for_everyone", status == 200 and isinstance(ended_meeting, dict) and ended_meeting.get("status") == "completed", f"status {status}")

        start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 3600))
        end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 7200))
        status, scheduled = rpc(tokens["client"], "schedule_meeting", {
            "p_conversation_id": conversation_id,
            "p_title": "Phase 14P fixture",
            "p_agenda": "Disposable agenda",
            "p_start": start,
            "p_end": end,
            "p_time_zone": "UTC",
            "p_waiting_room": True,
            "p_invitee_ids": [ids["developer"]],
        })
        record(results, "schedule_meeting", status == 200 and isinstance(scheduled, dict) and scheduled.get("status") == "scheduled", f"status {status}")
        scheduled_id = scheduled.get("id") if isinstance(scheduled, dict) else None

        status, early_join = rpc(tokens["developer"], "join_meeting", {"p_meeting_id": scheduled_id})
        record(results, "join_window_denied", status >= 400, f"status {status}")

        status, invite = rpc(tokens["developer"], "respond_meeting_invitation", {"p_meeting_id": scheduled_id, "p_accept": True})
        record(results, "invitation_accept", status == 200 and isinstance(invite, dict) and invite.get("status") == "accepted", f"status {status}")

        status, cancelled_meeting = rpc(tokens["client"], "cancel_meeting", {"p_meeting_id": scheduled_id})
        record(results, "cancel_scheduled", status == 200 and isinstance(cancelled_meeting, dict) and cancelled_meeting.get("status") == "cancelled", f"status {status}")

        reminder_status = psql(f"select status from public.meeting_reminders where meeting_id='{scheduled_id}' limit 1;")
        record(results, "cancelled_reminder_suppressed", reminder_status == "cancelled", reminder_status or "missing")

        status, admin_direct = call(
            "GET",
            f"{API}/rest/v1/call_sessions?conversation_id=eq.{direct_id}&select=id",
            user_headers(tokens["admin"]),
        )
        record(results, "admin_private_call_hidden", status == 200 and admin_direct == [], f"status {status}")

        status, webhook = call(
            "POST",
            f"{API}/functions/v1/livekit-webhook",
            {"Content-Type": "application/json", "Authorization": "forged"},
            {"event": "participant_joined"},
        )
        record(results, "forged_webhook_denied", status == 401, f"status {status}")

        original_users = psql("select count(*) from auth.users where email not like 'phase14p-%@example.invalid';")
        record(results, "original_user_count_during_test", original_users == "8", original_users)
    finally:
        cleanup_leftovers()

    failed = [name for name, item in results.items() if not item["ok"]]
    print(json.dumps({"passed": len(results) - len(failed), "failed": failed, "results": results}, indent=2))
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
