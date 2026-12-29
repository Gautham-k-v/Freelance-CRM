#!/usr/bin/env python3
"""Prove messaging cleanup keeps legitimate notifications.

Destructive work runs only on the disposable database
freelance_crm_phase14p_cleanup_test. Working-local postgres is never modified.
Does not print notification bodies, emails, or secrets.
"""
from __future__ import annotations

import subprocess
import sys
import uuid
from pathlib import Path

CONTAINER = "supabase_db_freelance-crm-local"
DISPOSABLE_DB = "freelance_crm_phase14p_cleanup_test"
FORBIDDEN_DB = "postgres"
DUMP = Path(__file__).resolve().parent / ".backups" / "phase14p-working-local-pre-identity-reconcile.dump"
RESTORED_IDS = (
    "15ac9924-0779-4c71-b8ed-95534c0cd8a1",
    "3fb2a52d-7c58-4c40-a4dd-1d029a10344a",
)


def run(command, check=True):
    result = subprocess.run(command, check=False, text=True, capture_output=True)
    if check and result.returncode != 0:
        raise SystemExit(result.stderr.strip() or result.stdout.strip() or "command failed")
    return result


def psql(database, sql):
    if database == FORBIDDEN_DB:
        raise SystemExit("cleanup regression refused the working database")
    output = subprocess.check_output(
        [
            "docker", "exec", "-i", CONTAINER, "psql", "-U", "postgres", "-d", database,
            "-v", "ON_ERROR_STOP=1", "-qAt", "-c", sql,
        ],
        text=True,
    ).strip()
    lines = [line for line in output.splitlines() if line and not line.startswith(("INSERT ", "UPDATE ", "DELETE "))]
    return "\n".join(lines)


def recreate_disposable():
    run(["docker", "exec", CONTAINER, "dropdb", "--if-exists", "-U", "postgres", DISPOSABLE_DB])
    run(["docker", "exec", CONTAINER, "createdb", "-U", "postgres", DISPOSABLE_DB])
    run(["docker", "cp", str(DUMP), f"{CONTAINER}:/tmp/phase14p-cleanup.dump"])
    restore = run(
        ["docker", "exec", CONTAINER, "pg_restore", "-U", "postgres", "-d", DISPOSABLE_DB, "--no-owner", "--no-acl", "/tmp/phase14p-cleanup.dump"],
        check=False,
    )
    run(["docker", "exec", CONTAINER, "rm", "-f", "/tmp/phase14p-cleanup.dump"])
    present = psql(DISPOSABLE_DB, "select count(*) from public.notifications;")
    if present != "4":
        raise SystemExit(f"disposable restore did not recover notifications: {present}; restore={restore.returncode}")


def fingerprints(database):
    notes = psql(
        database,
        """
        select id::text || '|' || recipient_user_id::text || '|' || coalesce(actor_user_id::text,'')
          || '|' || event_type || '|' || coalesce(project_id::text,'') || '|' || title
          || '|' || md5(coalesce(body,'')) || '|' || dedupe_key || '|' || created_at::text
        from public.notifications
        order by id
        """,
    )
    outbox = psql(
        database,
        """
        select id::text || '|' || notification_id::text || '|' || status || '|' || attempt_count::text
          || '|' || md5(recipient_email) || '|' || md5(subject) || '|' || md5(body) || '|' || created_at::text
        from public.email_outbox
        order by id
        """,
    )
    return notes, outbox


def cleanup_fixture(database, user_id, project_id, notification_id):
    psql(
        database,
        "delete from public.email_outbox where notification_id in ("
        f"select id from public.notifications where id='{notification_id}' "
        f"or recipient_user_id='{user_id}' or actor_user_id='{user_id}' or project_id={project_id})",
    )
    psql(
        database,
        "delete from public.notification_email_status where notification_id in ("
        f"select id from public.notifications where id='{notification_id}' "
        f"or recipient_user_id='{user_id}' or actor_user_id='{user_id}' or project_id={project_id})",
    )
    psql(
        database,
        "delete from public.notifications where "
        f"id='{notification_id}' or recipient_user_id='{user_id}' or actor_user_id='{user_id}' or project_id={project_id}",
    )


def main():
    if not DUMP.exists():
        raise SystemExit("protected backup dump is missing")
    recreate_disposable()
    before_notes, before_outbox = fingerprints(DISPOSABLE_DB)
    original_ids = set(psql(DISPOSABLE_DB, "select id from public.notifications order by id").splitlines())
    if not set(RESTORED_IDS).issubset(original_ids):
        raise SystemExit("restored notification identities are missing from the disposable copy")

    fixture_user = str(uuid.uuid4())
    fixture_project_lead = psql(
        DISPOSABLE_DB,
        "insert into public.leads (name, email, status) values ('phase14m-cleanup-lead', 'phase14m-cleanup@example.invalid', 'new') returning id;",
    )
    recipient = psql(DISPOSABLE_DB, "select recipient_user_id from public.notifications where id='%s';" % RESTORED_IDS[0])
    fixture_project = psql(
        DISPOSABLE_DB,
        "insert into public.projects (lead_id, name, budget, status) "
        f"values ({fixture_project_lead}, 'phase14m-cleanup-project', 1, 'in_progress') returning id;",
    )
    fixture_notification = str(uuid.uuid4())
    psql(
        DISPOSABLE_DB,
        "insert into public.notifications ("
        "id, recipient_user_id, actor_user_id, event_type, project_id, source_table, source_id, title, body, link_path, dedupe_key"
        ") values ("
        f"'{fixture_notification}', '{recipient}', '{recipient}', 'message.project', {fixture_project}, "
        "'project_messages', 'phase14mcleanup', 'New project message', 'Disposable fixture notice.', '/messages', "
        f"'message.project:phase14mcleanup:{fixture_notification.replace('-', '')}'"
        ");",
    )
    psql(
        DISPOSABLE_DB,
        "insert into public.email_outbox ("
        "notification_id, recipient_user_id, recipient_email, subject, body, template_key, dedupe_key, status"
        ") values ("
        f"'{fixture_notification}', '{recipient}', 'phase14m-cleanup@example.invalid', 'New project message', "
        "'Disposable fixture notice.', 'message.project', "
        f"'outbox.phase14mcleanup.{fixture_notification.replace('-', '')}', 'pending'"
        ");",
    )

    cleanup_fixture(DISPOSABLE_DB, fixture_user, int(fixture_project), fixture_notification)

    remaining_fixture = psql(DISPOSABLE_DB, f"select count(*) from public.notifications where id='{fixture_notification}';")
    remaining_fixture_outbox = psql(DISPOSABLE_DB, f"select count(*) from public.email_outbox where notification_id='{fixture_notification}';")
    after_notes, after_outbox = fingerprints(DISPOSABLE_DB)
    surviving = set(psql(DISPOSABLE_DB, "select id from public.notifications order by id").splitlines())
    title_matches = psql(
        DISPOSABLE_DB,
        "select count(*) from public.notifications where title in ('New message','New project message');",
    )

    psql(DISPOSABLE_DB, f"delete from public.projects where id={fixture_project};")
    psql(DISPOSABLE_DB, f"delete from public.leads where id={fixture_project_lead};")
    run(["docker", "exec", CONTAINER, "dropdb", "--if-exists", "-U", "postgres", DISPOSABLE_DB])

    ok = (
        remaining_fixture == "0"
        and remaining_fixture_outbox == "0"
        and surviving == original_ids
        and after_notes == before_notes
        and after_outbox == before_outbox
        and title_matches == "2"
        and set(RESTORED_IDS).issubset(surviving)
    )
    print({
        "ok": ok,
        "original_notifications": len(original_ids),
        "surviving_notifications": len(surviving),
        "legitimate_title_matches": title_matches,
        "fixture_notification_removed": remaining_fixture == "0",
        "fixture_outbox_removed": remaining_fixture_outbox == "0",
        "fingerprints_unchanged": after_notes == before_notes and after_outbox == before_outbox,
        "restored_ids_survived": set(RESTORED_IDS).issubset(surviving),
    })
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
