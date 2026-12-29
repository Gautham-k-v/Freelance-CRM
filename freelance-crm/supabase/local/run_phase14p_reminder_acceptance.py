#!/usr/bin/env python3
"""Local meeting reminder generation and dedupe.

Uses disposable fixtures and an explicitly invoked worker. Does not activate
hosted cron, email, or push delivery. Does not print secrets or tokens.
"""
from __future__ import annotations

import json
import time
import uuid

import run_phase14p_concurrency_acceptance as acc


def main():
    acc.cleanup()
    marker = "phase14p-" + uuid.uuid4().hex[:8]
    results = {}
    try:
        client = acc.provision(marker, "client", "client")
        developer = acc.provision(marker, "developer", "developer")
        lead = acc.psql(
            f"insert into public.leads (name, email, status) values ('{marker}-lead', '{marker}@example.invalid', 'new') returning id"
        )
        project = acc.psql(
            "insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) "
            f"values ({lead}, '{marker}-project', 1, 'in_progress', '{client}', '{developer}') returning id"
        )
        conversation = acc.psql(f"select public.ensure_project_conversation({project})")
        token = acc.sign_in(f"{marker}-client@example.invalid")
        start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 600))
        end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 3600))
        status, meeting = acc.rpc(token, "schedule_meeting", {
            "p_conversation_id": conversation,
            "p_title": "Phase 14P reminder",
            "p_agenda": "Disposable",
            "p_start": start,
            "p_end": end,
            "p_time_zone": "UTC",
            "p_waiting_room": True,
            "p_invitee_ids": [developer],
        })
        meeting_id = meeting.get("id") if isinstance(meeting, dict) else None
        acc.psql(
            f"update public.meeting_reminders set remind_at = timezone('utc', now()) - interval '1 second' where meeting_id='{meeting_id}'"
        )
        first = acc.call(
            "POST",
            f"{acc.API}/rest/v1/rpc/deliver_meeting_reminders",
            {"apikey": acc.SERVICE, "Authorization": f"Bearer {acc.SERVICE}", "Content-Type": "application/json"},
            {},
        )
        second = acc.call(
            "POST",
            f"{acc.API}/rest/v1/rpc/deliver_meeting_reminders",
            {"apikey": acc.SERVICE, "Authorization": f"Bearer {acc.SERVICE}", "Content-Type": "application/json"},
            {},
        )
        sent = acc.psql(f"select count(*) from public.meeting_reminders where meeting_id='{meeting_id}' and status='sent'")
        pending = acc.psql(f"select count(*) from public.meeting_reminders where meeting_id='{meeting_id}' and status='pending'")
        notes = acc.psql(
            "select count(*) from public.notifications where event_type='meeting.reminder' "
            f"and recipient_user_id in ('{client}','{developer}')"
        )
        results = {
            "scheduled": status == 200,
            "first_delivered": first[1],
            "second_delivered": second[1],
            "sent": sent,
            "pending": pending,
            "reminder_notifications": notes,
            "ok": status == 200 and first[1] == 2 and second[1] == 0 and sent == "2" and pending == "0" and notes == "2",
        }
    finally:
        acc.cleanup()
    results["originalUsers"] = acc.psql("select count(*) from auth.users")
    results["originalNotifications"] = acc.psql("select count(*) from public.notifications")
    print(json.dumps(results, indent=2))
    raise SystemExit(0 if results.get("ok") and results["originalUsers"] == "8" and results["originalNotifications"] == "4" else 1)


if __name__ == "__main__":
    main()
