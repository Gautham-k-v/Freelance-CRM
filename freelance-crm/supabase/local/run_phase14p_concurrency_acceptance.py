#!/usr/bin/env python3
"""Phase 14P concurrency, role, webhook, rate-limit, and capacity acceptance.

Creates disposable fixtures only. Does not print secrets, tokens, or passwords.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import subprocess
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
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
LIVEKIT_KEY = env_value(APP / "supabase/functions/.env.local", "LIVEKIT_API_KEY")
LIVEKIT_SECRET = env_value(APP / "supabase/functions/.env.local", "LIVEKIT_API_SECRET")


def psql(sql):
    output = subprocess.check_output(PSQL + ["-v", "ON_ERROR_STOP=1", "-qAt", "-c", sql], text=True).strip()
    lines = [line for line in output.splitlines() if line and not line.startswith(("INSERT ", "UPDATE ", "DELETE "))]
    return "\n".join(lines)


def call(method, url, headers, body=None, raw=None):
    import urllib.error
    import urllib.request

    data = raw if raw is not None else (None if body is None else json.dumps(body).encode())
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            payload = resp.read()
            try:
                parsed = json.loads(payload.decode() or "null")
            except Exception:
                parsed = None
            return resp.status, parsed
    except urllib.error.HTTPError as exc:
        payload = exc.read()
        try:
            parsed = json.loads(payload.decode() or "null")
        except Exception:
            parsed = None
        return exc.code, parsed


def user_headers(token):
    return {
        "apikey": ANON,
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
        "Origin": ORIGIN,
        "Prefer": "return=representation",
    }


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


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def webhook_auth(raw: bytes) -> str:
    header = b64url(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
    now = int(time.time())
    digest = base64.b64encode(hashlib.sha256(raw).digest()).decode()
    payload = b64url(json.dumps({
        "iss": LIVEKIT_KEY,
        "nbf": now - 10,
        "exp": now + 60,
        "sha256": digest,
    }, separators=(",", ":")).encode())
    signature = b64url(hmac.new(LIVEKIT_SECRET.encode(), f"{header}.{payload}".encode(), hashlib.sha256).digest())
    return f"{header}.{payload}.{signature}"


def post_webhook(event):
    raw = json.dumps(event, separators=(",", ":")).encode()
    return call(
        "POST",
        f"{API}/functions/v1/livekit-webhook",
        {"Content-Type": "application/webhook+json", "Authorization": webhook_auth(raw)},
        raw=raw,
    )


def decode_jwt_payload(token):
    payload = token.split(".")[1]
    padded = payload + "=" * (-len(payload) % 4)
    return json.loads(base64.urlsafe_b64decode(padded.encode()))


def create_user(email):
    status, body = call(
        "POST",
        f"{API}/auth/v1/admin/users",
        {"apikey": SERVICE, "Authorization": f"Bearer {SERVICE}", "Content-Type": "application/json"},
        {"email": email, "password": PASSWORD, "email_confirm": True, "app_metadata": {"crm_provisioned": "admin_fixture"}},
    )
    if status not in (200, 201) or not body or not body.get("id"):
        raise SystemExit("fixture user create failed")
    return body["id"]


def sign_in(email):
    status, body = call(
        "POST",
        f"{API}/auth/v1/token?grant_type=password",
        {"apikey": ANON, "Content-Type": "application/json"},
        {"email": email, "password": PASSWORD},
    )
    if status != 200 or not body:
        return None
    return body.get("access_token")


def record(results, name, ok, detail):
    results[name] = {"ok": bool(ok), "detail": detail}


def cleanup():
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
        psql(f"delete from public.meeting_webhook_events where meeting_id is null or meeting_id not in (select id from public.meetings)")
    for user_id in ids:
        psql(
            "delete from public.email_outbox where notification_id in ("
            f"select id from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}')"
        )
        psql(f"delete from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}'")
    psql("delete from public.conversations where project_id in (select id from public.projects where name like 'phase14p-%')")
    psql("delete from public.projects where name like 'phase14p-%'")
    psql("delete from public.leads where name like 'phase14p-%'")
    for user_id in ids:
        psql(
            "delete from public.email_outbox where notification_id in ("
            f"select id from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}')"
        )
        psql(f"delete from public.notifications where recipient_user_id='{user_id}' or actor_user_id='{user_id}'")
        psql(f"delete from public.meeting_rate_limits where user_id='{user_id}'")
        psql(f"delete from public.invite_password_ready where user_id='{user_id}'")
        psql(f"delete from public.employees where user_id='{user_id}'")
        psql(f"delete from public.employers where user_id='{user_id}'")
        psql(f"delete from public.clients where user_id='{user_id}'")
        psql(f"delete from public.account_lifecycle_audit where target_user_id='{user_id}' or actor_user_id='{user_id}'")
        call("DELETE", f"{API}/auth/v1/admin/users/{user_id}", {"apikey": SERVICE, "Authorization": f"Bearer {SERVICE}"})
    subprocess.run(["python3", str(APP / "supabase/local/reconcile_meeting_media.py")], check=False, capture_output=True)


def provision(marker, key, role, status="active"):
    user_id = create_user(f"{marker}-{key}@example.invalid")
    psql(f"insert into public.invite_password_ready (user_id) values ('{user_id}') on conflict do nothing")
    role_sql = "null" if not role else f"'{role}'"
    psql(f"update public.profiles set role={role_sql}, status='{status}', full_name='Phase 14P fixture' where id='{user_id}'")
    if role == "client":
        psql(f"insert into public.clients (user_id, company_name) values ('{user_id}', 'Phase 14P') on conflict do nothing")
    elif role == "developer":
        psql(f"insert into public.employees (user_id, employee_code) values ('{user_id}', 'P14P-{key[:8]}') on conflict do nothing")
    elif role == "employer":
        psql(f"insert into public.employers (user_id, company_name) values ('{user_id}', 'Phase 14P') on conflict do nothing")
    return user_id


def conversation_id(body):
    if isinstance(body, str):
        return body
    if isinstance(body, dict):
        return body.get("id") or body.get("conversation_id")
    return None


def wait_livekit():
    for _ in range(20):
        try:
            status, _ = call("GET", "http://127.0.0.1:7880/", {})
            if status == 200:
                return True
        except Exception:
            pass
        time.sleep(0.5)
    return False


def main():
    results = {}
    marker = "phase14p-" + uuid.uuid4().hex[:8]
    cleanup()
    livekit_stopped = False
    try:
        ids = {
            "client": provision(marker, "client", "client"),
            "developer": provision(marker, "developer", "developer"),
            "employer": provision(marker, "employer", "employer"),
            "admin": provision(marker, "admin", "admin"),
            "other_client": provision(marker, "other_client", "client"),
            "other_dev": provision(marker, "other_dev", "developer"),
            "other_emp": provision(marker, "other_emp", "employer"),
            "pending": provision(marker, "pending", "client", "pending_approval"),
            "rejected": provision(marker, "rejected", "client", "rejected"),
            "inactive": provision(marker, "inactive", "developer", "inactive"),
            "incomplete": provision(marker, "incomplete", "developer", "pending_verification"),
            "norole": provision(marker, "norole", "", "pending_approval"),
        }
        extras = [provision(marker, f"cap{i}", "developer") for i in range(8)]
        lead = psql(f"insert into public.leads (name, email, status) values ('{marker}-lead', '{marker}@example.invalid', 'new') returning id")
        project = psql(
            "insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) "
            f"values ({lead}, '{marker}-project', 1, 'in_progress', '{ids['client']}', '{ids['developer']}', '{ids['employer']}') returning id"
        )
        project_conversation = psql(f"select public.ensure_project_conversation({project})")
        tokens = {key: sign_in(f"{marker}-{key}@example.invalid") for key in ids}
        tokens.update({f"cap{i}": sign_in(f"{marker}-cap{i}@example.invalid") for i in range(8)})
        record(results, "fixture_sessions", all(tokens.values()), "all fixture sessions issued")

        status, body = rpc(tokens["client"], "open_direct_conversation", {"p_other": ids["developer"]})
        direct = conversation_id(body) or psql(
            "select id from public.conversations where kind='direct' and "
            f"((direct_user_low='{ids['client']}' and direct_user_high='{ids['developer']}') or "
            f"(direct_user_low='{ids['developer']}' and direct_user_high='{ids['client']}'))"
        )

        record(results, "pending_denied", rpc(tokens["pending"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})[0] >= 400, "pending")
        record(results, "rejected_denied", rpc(tokens["rejected"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})[0] >= 400, "rejected")
        record(results, "inactive_denied", rpc(tokens["inactive"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": True})[0] >= 400, "inactive")
        record(results, "incomplete_denied", rpc(tokens["incomplete"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": True})[0] >= 400, "incomplete")
        record(results, "empty_role_denied", rpc(tokens["norole"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})[0] >= 400, "empty role")
        record(results, "anonymous_denied", rpc(None, "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})[0] in (401, 403), "anonymous")
        record(results, "unrelated_developer_denied", rpc(tokens["other_dev"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": True})[0] >= 400, "unrelated developer")
        record(results, "unrelated_employer_denied", rpc(tokens["other_emp"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": True})[0] >= 400, "unrelated employer")
        other_list = rpc(tokens["other_client"], "list_meetings", {"p_conversation_id": project_conversation, "p_limit": 20})
        record(results, "unrelated_client_history_denied", other_list[0] >= 400 or other_list[1] in ([], None), f"status {other_list[0]}")

        status, ringing_call = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "video"})
        private_meeting = ringing_call.get("meeting_id") if isinstance(ringing_call, dict) else None
        admin_get = rpc(tokens["admin"], "get_meeting", {"p_meeting_id": private_meeting})
        record(results, "admin_private_meeting_denied", admin_get[0] >= 400, f"status {admin_get[0]}")
        if isinstance(ringing_call, dict) and ringing_call.get("id"):
            rpc(tokens["client"], "cancel_direct_call", {"p_call_id": ringing_call["id"]})

        def start_call(token):
            return rpc(token, "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "video"})

        with ThreadPoolExecutor(max_workers=2) as pool:
            first, second = list(pool.map(start_call, [tokens["client"], tokens["client"]]))
        ringing = psql(f"select count(*) from public.call_sessions where conversation_id='{direct}' and status='ringing'")
        record(results, "simultaneous_direct_call_creation", ringing == "1", f"ringing {ringing} statuses {[first[0], second[0]]}")
        call_id = psql(f"select id from public.call_sessions where conversation_id='{direct}' and status='ringing'")
        rpc(tokens["client"], "cancel_direct_call", {"p_call_id": call_id})

        with ThreadPoolExecutor(max_workers=2) as pool:
            cross = list(pool.map(start_call, [tokens["client"], tokens["developer"]]))
        open_calls = psql(f"select count(*) from public.call_sessions where conversation_id='{direct}' and status in ('ringing','accepted')")
        record(results, "cross_calling", open_calls == "1", f"open {open_calls} statuses {[item[0] for item in cross]}")
        open_id = psql(f"select id from public.call_sessions where conversation_id='{direct}' and status in ('ringing','accepted') limit 1")
        if open_id:
            rpc(tokens["client"], "end_direct_call", {"p_call_id": open_id})
            rpc(tokens["developer"], "end_direct_call", {"p_call_id": open_id})
            rpc(tokens["client"], "cancel_direct_call", {"p_call_id": open_id})

        status, call_row = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})
        call_id = call_row.get("id") if isinstance(call_row, dict) else None
        with ThreadPoolExecutor(max_workers=2) as pool:
            accept_future = pool.submit(rpc, tokens["developer"], "accept_direct_call", {"p_call_id": call_id, "p_session_key": "deviceaccept01"})
            cancel_future = pool.submit(rpc, tokens["client"], "cancel_direct_call", {"p_call_id": call_id})
            accept_future.result()
            cancel_future.result()
        final_status = psql(f"select status from public.call_sessions where id='{call_id}'")
        record(results, "accept_versus_cancel", final_status in ("accepted", "cancelled", "ended"), f"status {final_status}")
        if final_status == "accepted":
            rpc(tokens["client"], "end_direct_call", {"p_call_id": call_id})

        status, call_row = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})
        call_id = call_row.get("id") if isinstance(call_row, dict) else None
        psql(f"update public.call_sessions set timeout_at = timezone('utc', now()) - interval '1 second' where id='{call_id}'")
        with ThreadPoolExecutor(max_workers=2) as pool:
            pool.submit(rpc, tokens["developer"], "accept_direct_call", {"p_call_id": call_id, "p_session_key": "deviceaccept02"}).result()
            pool.submit(rpc, tokens["client"], "reconcile_meeting_timeouts", {}).result()
        timeout_status = psql(f"select status from public.call_sessions where id='{call_id}'")
        record(results, "accept_versus_timeout", timeout_status in ("accepted", "missed", "ended"), f"status {timeout_status}")
        if timeout_status == "accepted":
            rpc(tokens["client"], "end_direct_call", {"p_call_id": call_id})

        status, call_row = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "video"})
        call_id = call_row.get("id") if isinstance(call_row, dict) else None
        with ThreadPoolExecutor(max_workers=2) as pool:
            pool.submit(rpc, tokens["developer"], "accept_direct_call", {"p_call_id": call_id, "p_session_key": "multidevice001"}).result()
            pool.submit(rpc, tokens["developer"], "accept_direct_call", {"p_call_id": call_id, "p_session_key": "multidevice002"}).result()
        accepted = psql(f"select status from public.call_sessions where id='{call_id}'")
        record(results, "multiple_device_acceptance", accepted == "accepted", f"status {accepted}")
        rpc(tokens["client"], "end_direct_call", {"p_call_id": call_id})

        def start_meeting(_token):
            return rpc(tokens["client"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": False})

        with ThreadPoolExecutor(max_workers=2) as pool:
            meetings = list(pool.map(start_meeting, [1, 2]))
        open_meetings = psql(f"select count(*) from public.meetings where conversation_id='{project_conversation}' and status in ('waiting','active')")
        record(results, "simultaneous_meeting_creation", open_meetings == "1", f"open {open_meetings} statuses {[item[0] for item in meetings]}")
        meeting_id = psql(f"select id from public.meetings where conversation_id='{project_conversation}' and status in ('waiting','active')")

        rpc(tokens["client"], "end_meeting_for_everyone", {"p_meeting_id": meeting_id})
        status, meeting = rpc(tokens["client"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": True})
        meeting_id = meeting.get("id") if isinstance(meeting, dict) else None
        rpc(tokens["developer"], "join_meeting", {"p_meeting_id": meeting_id})
        with ThreadPoolExecutor(max_workers=2) as pool:
            pool.submit(rpc, tokens["client"], "admit_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["developer"]}).result()
            pool.submit(rpc, tokens["client"], "admit_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["developer"]}).result()
        admitted = psql(f"select count(*) from public.meeting_participants where meeting_id='{meeting_id}' and user_id='{ids['developer']}' and admission_state='admitted'")
        record(results, "concurrent_admission", admitted == "1", f"admitted {admitted}")

        rpc(tokens["client"], "end_meeting_for_everyone", {"p_meeting_id": meeting_id})
        status, meeting = rpc(tokens["client"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": False})
        meeting_id = meeting.get("id") if isinstance(meeting, dict) else None
        for extra in extras:
            psql(
                "insert into public.project_assignments (project_id, user_id, project_role, responsibility) "
                f"values ({project}, '{extra}', 'support', 'capacity') on conflict do nothing"
            )
        join_results = []

        def join_extra(index):
            join_results.append(rpc(tokens[f"cap{index}"], "join_meeting", {"p_meeting_id": meeting_id})[0])

        threads = [threading.Thread(target=join_extra, args=(i,)) for i in range(8)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        admitted_count = int(psql(f"select count(*) from public.meeting_participants where meeting_id='{meeting_id}' and admission_state='admitted' and removed_at is null"))
        record(results, "capacity_race", admitted_count <= 8 and 400 in join_results, f"admitted {admitted_count} joins {sorted(join_results)}")

        rpc(tokens["client"], "end_meeting_for_everyone", {"p_meeting_id": meeting_id})
        status, meeting = rpc(tokens["client"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": False})
        meeting_id = meeting.get("id") if isinstance(meeting, dict) else None
        rpc(tokens["developer"], "join_meeting", {"p_meeting_id": meeting_id})
        with ThreadPoolExecutor(max_workers=2) as pool:
            pool.submit(rpc, tokens["client"], "transfer_meeting_host", {"p_meeting_id": meeting_id, "p_user_id": ids["developer"]}).result()
            pool.submit(rpc, tokens["client"], "remove_meeting_participant", {"p_meeting_id": meeting_id, "p_user_id": ids["developer"]}).result()
        host_now = psql(f"select host_user_id from public.meetings where id='{meeting_id}'")
        developer_state = psql(f"select coalesce(admission_state, 'missing') from public.meeting_participants where meeting_id='{meeting_id}' and user_id='{ids['developer']}'")
        consistent = (
            (host_now == ids["developer"] and developer_state == "admitted")
            or (host_now == ids["client"] and developer_state == "removed")
        )
        record(results, "host_transfer_versus_removal", consistent, f"host_is_developer {host_now == ids['developer']} state {developer_state or 'missing'}")

        current_host = psql(f"select host_user_id from public.meetings where id='{meeting_id}'")
        host_token = tokens["client"] if current_host == ids["client"] else tokens["developer"]
        if current_host == ids["developer"]:
            rpc(tokens["developer"], "end_meeting_for_everyone", {"p_meeting_id": meeting_id})
            status, meeting = rpc(tokens["client"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": False})
            meeting_id = meeting.get("id") if isinstance(meeting, dict) else None
            host_token = tokens["client"]
        rpc(host_token, "set_meeting_lock", {"p_meeting_id": meeting_id, "p_locked": True})
        lock_join = rpc(tokens["employer"], "join_meeting", {"p_meeting_id": meeting_id})
        record(results, "lock_versus_join", lock_join[0] >= 400, f"status {lock_join[0]}")

        rpc(host_token, "set_meeting_lock", {"p_meeting_id": meeting_id, "p_locked": False})
        rpc(tokens["developer"], "join_meeting", {"p_meeting_id": meeting_id})
        rpc(host_token, "set_meeting_screen_share_policy", {"p_meeting_id": meeting_id, "p_policy": "host_only"})
        guest_token = issue_token(tokens["developer"], meeting_id)
        guest_sources = []
        if guest_token[0] == 200 and isinstance(guest_token[1], dict) and guest_token[1].get("token"):
            claims = decode_jwt_payload(guest_token[1]["token"])
            video = claims.get("video") or {}
            guest_sources = video.get("canPublishSources") or []
            admin_grant = bool(video.get("roomAdmin"))
        else:
            admin_grant = True
        record(
            results,
            "screen_share_policy_media_grant",
            guest_token[0] == 200 and "screen_share" not in [str(item).lower() for item in guest_sources] and not admin_grant,
            f"status {guest_token[0]} sources {guest_sources}",
        )

        psql(f"update public.profiles set status='inactive' where id='{ids['developer']}'")
        deactivated = issue_token(tokens["developer"], meeting_id)
        record(results, "deactivation_versus_token", deactivated[0] >= 400, f"status {deactivated[0]}")
        psql(f"update public.profiles set status='active' where id='{ids['developer']}'")

        psql(f"update public.projects set developer_user_id=null where id={project}")
        revoked = issue_token(tokens["developer"], meeting_id)
        record(results, "membership_removal_versus_token", revoked[0] >= 400, f"status {revoked[0]}")
        psql(f"update public.projects set developer_user_id='{ids['developer']}' where id={project}")

        room_name = psql(f"select room_name from public.meetings where id='{meeting_id}'")
        identity = psql(
            "select livekit_identity from public.meeting_connection_sessions "
            f"where meeting_id='{meeting_id}' order by issued_at desc limit 1"
        )
        event_id = "EV_" + uuid.uuid4().hex[:16]
        first_hook = post_webhook({
            "event": "participant_joined",
            "id": event_id,
            "room": {"name": room_name},
            "participant": {"identity": identity or "mcs_missing"},
        })
        second_hook = post_webhook({
            "event": "participant_joined",
            "id": event_id,
            "room": {"name": room_name},
            "participant": {"identity": identity or "mcs_missing"},
        })
        recorded = psql(f"select count(*) from public.meeting_webhook_events where event_id='{event_id}'")
        record(
            results,
            "duplicate_webhook_delivery",
            first_hook[0] == 200 and second_hook[0] == 200 and recorded == "1" and (second_hook[1] or {}).get("duplicate") is True,
            f"first {first_hook[0]} second {second_hook[0]} rows {recorded}",
        )
        delayed = post_webhook({
            "event": "participant_left",
            "id": "EV_" + uuid.uuid4().hex[:16],
            "room": {"name": room_name},
            "participant": {"identity": identity or "mcs_missing"},
        })
        late_join = post_webhook({
            "event": "participant_joined",
            "id": "EV_" + uuid.uuid4().hex[:16],
            "room": {"name": room_name},
            "participant": {"identity": identity or "mcs_missing"},
        })
        record(results, "out_of_order_webhook", delayed[0] == 200 and late_join[0] == 200, f"left {delayed[0]} join {late_join[0]}")

        rpc(host_token, "end_meeting_for_everyone", {"p_meeting_id": meeting_id})
        ended_token = issue_token(tokens["client"], meeting_id)
        record(results, "meeting_end_versus_reconnect", ended_token[0] >= 400, f"status {ended_token[0]}")
        ended_status = psql(f"select status from public.meetings where id='{meeting_id}'")
        delayed_after_end = post_webhook({
            "event": "room_started",
            "id": "EV_" + uuid.uuid4().hex[:16],
            "room": {"name": room_name},
        })
        still_ended = psql(f"select status from public.meetings where id='{meeting_id}'")
        record(results, "delayed_webhook_does_not_reopen", delayed_after_end[0] == 200 and still_ended == ended_status == "completed", f"status {still_ended}")

        forged = call("POST", f"{API}/functions/v1/livekit-webhook", {"Content-Type": "application/json", "Authorization": "forged"}, {"id": "evt"})
        record(results, "forged_webhook_denied", forged[0] == 401, f"forged {forged[0]}")

        status, retry_meeting = rpc(tokens["client"], "start_conversation_meeting", {"p_conversation_id": project_conversation, "p_media_mode": "video", "p_waiting_room": False})
        retry_meeting_id = retry_meeting.get("id") if isinstance(retry_meeting, dict) else None
        subprocess.run(["docker", "stop", "freelance-crm-livekit-local"], check=False, capture_output=True)
        livekit_stopped = True
        rpc(tokens["client"], "end_meeting_for_everyone", {"p_meeting_id": retry_meeting_id})
        failed_run = subprocess.run(["python3", str(APP / "supabase/local/reconcile_meeting_media.py")], capture_output=True, text=True)
        failed_count = psql(
            "select count(*) from public.meeting_media_commands "
            f"where meeting_id='{retry_meeting_id}' and status='failed'"
        )
        subprocess.run(["docker", "start", "freelance-crm-livekit-local"], check=False, capture_output=True)
        livekit_stopped = False
        recovered_health = wait_livekit()
        retry = subprocess.run(["python3", str(APP / "supabase/local/reconcile_meeting_media.py")], capture_output=True, text=True)
        remaining_failed = psql(
            "select count(*) from public.meeting_media_commands "
            f"where meeting_id='{retry_meeting_id}' and status='failed'"
        )
        confirmed = psql(
            "select count(*) from public.meeting_media_commands "
            f"where meeting_id='{retry_meeting_id}' and status='confirmed'"
        )
        record(
            results,
            "media_admin_retry",
            recovered_health and int(failed_count or "0") >= 1 and retry.returncode == 0 and remaining_failed == "0" and int(confirmed or "0") >= 1,
            f"failed_during {failed_count} confirmed {confirmed} retry_exit {retry.returncode} remaining {remaining_failed} first_exit {failed_run.returncode} start {status}",
        )

        group_status, group_body = rpc(tokens["client"], "create_group_conversation", {
            "p_title": "Phase 14P group",
            "p_description": "Disposable",
            "p_member_ids": [ids["developer"]],
        })
        group_id = conversation_id(group_body)
        group_meeting = None
        if group_status == 200 and group_id:
            started = rpc(tokens["client"], "start_conversation_meeting", {"p_conversation_id": group_id, "p_media_mode": "video", "p_waiting_room": False})
            group_meeting = started[1].get("id") if isinstance(started[1], dict) else None
            rpc(tokens["developer"], "join_meeting", {"p_meeting_id": group_meeting})
            rpc(tokens["client"], "remove_group_member", {"p_conversation_id": group_id, "p_user_id": ids["developer"]})
            removed_group = issue_token(tokens["developer"], group_meeting)
            record(results, "removed_group_member_denied", removed_group[0] >= 400, f"status {removed_group[0]}")
            rpc(tokens["client"], "end_meeting_for_everyone", {"p_meeting_id": group_meeting})
        else:
            record(results, "removed_group_member_denied", False, f"group status {group_status}")

        limited = 0
        for _ in range(12):
            status, body = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})
            if status >= 400:
                limited += 1
            elif isinstance(body, dict) and body.get("id"):
                rpc(tokens["client"], "cancel_direct_call", {"p_call_id": body["id"]})
        record(results, "call_create_rate_limit", limited > 0, f"denied {limited}")
        psql(f"delete from public.meeting_rate_limits where user_id='{ids['client']}'")
        recovered = rpc(tokens["client"], "start_direct_call", {"p_conversation_id": direct, "p_media_mode": "audio"})
        record(results, "rate_limit_recovery", recovered[0] == 200, f"status {recovered[0]}")
        if recovered[0] == 200 and isinstance(recovered[1], dict):
            rpc(tokens["client"], "cancel_direct_call", {"p_call_id": recovered[1]["id"]})
    except Exception as error:
        record(results, "run", False, str(error))
    finally:
        if livekit_stopped:
            subprocess.run(["docker", "start", "freelance-crm-livekit-local"], check=False, capture_output=True)
            wait_livekit()
        cleanup()

    failed = [name for name, item in results.items() if not item["ok"]]
    print(json.dumps({
        "passed": len(results) - len(failed),
        "failed": failed,
        "results": results,
        "originalUsers": psql("select count(*) from auth.users"),
    }, indent=2))
    raise SystemExit(1 if failed or psql("select count(*) from auth.users") != "8" else 0)


if __name__ == "__main__":
    main()
