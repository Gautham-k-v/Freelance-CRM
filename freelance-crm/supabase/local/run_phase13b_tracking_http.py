#!/usr/bin/env python3
"""Genuine working-local HTTP checks for the public tracking Edge Function.

Creates disposable fixtures, exercises the live function, and removes only
those fixtures. Does not print secrets, raw tokens, or token hashes.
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
PASSWORD = "Phase13bHttp1"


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


def call(method, url, headers, body=None, raw=None):
    data = raw if raw is not None else (None if body is None else json.dumps(body).encode())
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            payload = resp.read()
            try:
                parsed = json.loads(payload.decode() or "null")
            except Exception:
                parsed = None
            return resp.status, parsed, dict(resp.headers)
    except urllib.error.HTTPError as exc:
        payload = exc.read()
        try:
            parsed = json.loads(payload.decode() or "null")
        except Exception:
            parsed = {"raw": payload.decode(errors="replace")[:120]}
        return exc.code, parsed, dict(exc.headers)


def record(results, name, passed, detail):
    results.append((name, passed, detail))
    print(f"{name}: {'PASS' if passed else 'FAIL'} {detail}")


def main():
    results = []
    marker = "phase13bhttp-" + uuid.uuid4().hex[:8]
    email = marker + "-admin@example.invalid"
    user_id = None
    project_id = None
    token = None

    try:
        status, body, _ = call(
            "POST",
            API + "/auth/v1/admin/users",
            {"apikey": SERVICE, "Authorization": f"Bearer {SERVICE}", "Content-Type": "application/json"},
            {
                "email": email,
                "password": PASSWORD,
                "email_confirm": True,
                "app_metadata": {"crm_provisioned": "admin_fixture"},
            },
        )
        if status not in (200, 201) or not isinstance(body, dict) or not body.get("id"):
            raise RuntimeError("admin user create failed status=" + str(status))
        user_id = body["id"]
        psql(
            f"""
            insert into public.invite_password_ready (user_id) values ('{user_id}')
            on conflict (user_id) do nothing;
            update public.profiles set role = 'admin', status = 'active', email = '{email}', full_name = 'Phase 13B HTTP'
            where id = '{user_id}';
            insert into public.leads (name, email, status)
            values ('{marker}-lead', '{marker}-lead@example.invalid', 'new');
            insert into public.projects (lead_id, name, budget, status, progress, deadline)
            select id, '{marker}-project', 1000, 'pending', 40, date '2026-10-01'
            from public.leads where name = '{marker}-lead';
            """
        )
        project_id = psql(f"select id from public.projects where name = '{marker}-project';")
        psql(
            f"""
            insert into public.project_milestones (project_ref, project_id, title, detail, status, position)
            values ('{project_id}', {project_id}, 'Internal milestone', 'hidden', 'done', 1);
            insert into public.project_updates (project_ref, project_id, author_id, body)
            values ('{project_id}', {project_id}, '{user_id}', 'Internal update');
            """
        )

        status, session, _ = call(
            "POST",
            API + "/auth/v1/token?grant_type=password",
            {"apikey": ANON, "Content-Type": "application/json"},
            {"email": email, "password": PASSWORD},
        )
        access = session.get("access_token") if isinstance(session, dict) else None
        if status != 200 or not access:
            raise RuntimeError("admin sign-in failed")
        user = {
            "apikey": ANON,
            "Authorization": f"Bearer {access}",
            "Content-Type": "application/json",
        }
        call("POST", API + "/rest/v1/rpc/admin_save_project_public_profile", user, {
            "target_project_id": int(project_id),
            "next_public_title": "HTTP Public",
            "next_public_status": "in_progress",
            "next_show_progress": True,
            "next_show_deadline": True,
        })
        call("POST", API + "/rest/v1/rpc/admin_set_project_public_sharing", user, {
            "target_project_id": int(project_id),
            "next_sharing_enabled": True,
        })
        milestone_id = psql(f"select id from public.project_milestones where project_id = {project_id} limit 1;")
        update_id = psql(f"select id from public.project_updates where project_id = {project_id} limit 1;")
        call("POST", API + "/rest/v1/rpc/admin_publish_project_milestone", user, {
            "target_project_id": int(project_id),
            "target_milestone_id": milestone_id,
            "next_public_title": "Approved HTTP milestone",
        })
        call("POST", API + "/rest/v1/rpc/admin_publish_project_update", user, {
            "target_project_id": int(project_id),
            "target_update_id": update_id,
            "next_public_body": "Approved HTTP update",
        })
        status, generated, _ = call("POST", API + "/rest/v1/rpc/admin_generate_project_tracking_link", user, {
            "target_project_id": int(project_id),
            "expires_in_days": 90,
            "next_label": "http",
        })
        if status != 200 or not isinstance(generated, list) or not generated:
            raise RuntimeError("link generation failed")
        token = generated[0]["tracking_token"]

        public_headers = {
            "apikey": ANON,
            "Content-Type": "application/json",
            "Origin": ORIGIN,
        }
        status, payload, headers = call(
            "POST",
            API + "/functions/v1/read-project-tracking",
            public_headers,
            {"token": token},
        )
        allow = isinstance(payload, dict) and set(payload) == {
            "public_title", "public_status", "progress", "deadline", "milestones", "updates", "last_public_update_at"
        }
        private_leak = isinstance(payload, dict) and any(
            needle in json.dumps(payload)
            for needle in ("Internal", "hidden", user_id, "client_user_id", token)
        )
        record(results, "valid_anonymous_read", status == 200 and allow and not private_leak, f"status={status}")
        record(
            results,
            "security_headers",
            {k.lower(): v for k, v in headers.items()}.get("cache-control") == "no-store"
            and {k.lower(): v for k, v in headers.items()}.get("referrer-policy") == "no-referrer"
            and {k.lower(): v for k, v in headers.items()}.get("x-content-type-options") == "nosniff"
            and {k.lower(): v for k, v in headers.items()}.get("access-control-allow-origin") == ORIGIN,
            "no-store, no-referrer, nosniff, allowlisted origin",
        )

        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"})
        record(results, "unknown_token", status == 404 and payload == {"error": "This tracking link is unavailable."}, f"status={status}")
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": "short"})
        record(results, "malformed_token", status == 404 and payload == {"error": "This tracking link is unavailable."}, f"status={status}")
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": token, "project_id": 1})
        record(results, "unexpected_project_id_rejected", status == 400, f"status={status}")
        status, payload, _ = call("GET", API + "/functions/v1/read-project-tracking", public_headers)
        record(results, "get_rejected", status == 405, f"status={status}")
        status, payload, _ = call(
            "POST",
            API + "/functions/v1/read-project-tracking",
            public_headers,
            raw=b"{not-json",
        )
        record(results, "invalid_json", status == 400, f"status={status}")
        status, payload, _ = call(
            "POST",
            API + "/functions/v1/read-project-tracking",
            public_headers,
            raw=b'{"token":"' + (b"a" * 2000) + b'"}',
        )
        record(results, "oversized_body", status == 413, f"status={status}")

        status, payload, headers = call(
            "POST",
            API + "/functions/v1/read-project-tracking",
            {**public_headers, "Origin": "https://evil.example"},
            {"token": token},
        )
        record(
            results,
            "disallowed_origin",
            status == 403 and headers.get("Access-Control-Allow-Origin") not in ("*", "https://evil.example"),
            f"status={status}",
        )
        status, payload, headers = call(
            "POST",
            API + "/functions/v1/read-project-tracking",
            {"apikey": ANON, "Content-Type": "application/json"},
            {"token": "ccccccccccccccccccccccccccccccccccccccccccc"},
        )
        record(results, "originless_still_validated", status == 404, f"status={status}")

        status, link_rows, _ = call("POST", API + "/rest/v1/rpc/admin_read_project_tracking_link_status", user, {"target_project_id": int(project_id)})
        current_link_id = link_rows[0]["link_id"] if isinstance(link_rows, list) and link_rows else None
        call("POST", API + "/rest/v1/rpc/admin_revoke_project_tracking_link", user, {"target_project_id": int(project_id), "expected_link_id": current_link_id})
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": token})
        record(results, "revoked_token", status == 404 and payload == {"error": "This tracking link is unavailable."}, f"status={status}")

        status, generated, _ = call("POST", API + "/rest/v1/rpc/admin_generate_project_tracking_link", user, {
            "target_project_id": int(project_id),
            "expires_in_days": 1,
        })
        token = generated[0]["tracking_token"]
        old = token
        status, link_rows, _ = call("POST", API + "/rest/v1/rpc/admin_read_project_tracking_link_status", user, {"target_project_id": int(project_id)})
        current_link_id = next((row["link_id"] for row in (link_rows or []) if row.get("usable")), None)
        status, generated, _ = call("POST", API + "/rest/v1/rpc/admin_rotate_project_tracking_link", user, {
            "target_project_id": int(project_id),
            "expected_link_id": current_link_id,
            "expires_in_days": 1,
        })
        token = generated[0]["tracking_token"]
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": old})
        record(results, "rotated_old_token", status == 404, f"status={status}")
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": token})
        record(results, "rotated_new_token", status == 200, f"status={status}")

        psql(f"update public.project_tracking_links set created_at = timezone('utc', now()) - interval '2 days', expires_at = timezone('utc', now()) - interval '1 hour' where project_id = {project_id} and revoked_at is null;")
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": token})
        record(results, "expired_token", status == 404, f"status={status}")

        psql(f"update public.project_tracking_links set expires_at = timezone('utc', now()) + interval '1 day' where project_id = {project_id} and revoked_at is null;")
        call("POST", API + "/rest/v1/rpc/admin_set_project_public_sharing", user, {
            "target_project_id": int(project_id),
            "next_sharing_enabled": False,
        })
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": token})
        record(results, "disabled_sharing", status == 404, f"status={status}")

        status, payload, _ = call(
            "GET",
            API + "/rest/v1/projects?select=id,name",
            {"apikey": ANON, "Authorization": f"Bearer {ANON}"},
        )
        record(results, "anon_projects_denied", status in (401, 403), f"status={status}")
        status, payload, _ = call(
            "POST",
            API + "/rest/v1/rpc/read_public_project_tracking",
            {"apikey": ANON, "Authorization": f"Bearer {ANON}", "Content-Type": "application/json"},
            {"p_token_hash": "\\x" + ("00" * 32)},
        )
        record(results, "anon_reader_rpc_denied", status in (401, 403, 404), f"status={status}")

        psql("revoke execute on function public.consume_project_tracking_limit(text, text, integer, integer) from service_role;")
        status, payload, _ = call("POST", API + "/functions/v1/read-project-tracking", public_headers, {"token": token})
        psql("grant execute on function public.consume_project_tracking_limit(text, text, integer, integer) to postgres, service_role;")
        record(results, "limiter_failure_closed", status == 503, f"status={status}")

        psql("delete from public.project_tracking_rate_limits;")
        limited = None
        for _ in range(121):
            status, payload, _ = call(
                "POST",
                API + "/functions/v1/read-project-tracking",
                {**public_headers, "X-Forwarded-For": "203.0.113.50"},
                {"token": "ddddddddddddddddddddddddddddddddddddddddddd"},
            )
            if status == 429:
                limited = status
                break
        spoof_status, _, _ = call(
            "POST",
            API + "/functions/v1/read-project-tracking",
            {**public_headers, "X-Forwarded-For": "198.51.100.20"},
            {"token": "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"},
        )
        real_ip_status, _, _ = call(
            "POST",
            API + "/functions/v1/read-project-tracking",
            {**public_headers, "X-Real-IP": "198.51.100.77"},
            {"token": "fffffffffffffffffffffffffffffffffffffffffff"},
        )
        record(results, "rate_limit_threshold", limited == 429, f"status={limited}")
        record(results, "spoofed_forwarded_for_no_bypass", spoof_status == 429, f"status={spoof_status}")
        record(results, "spoofed_real_ip_no_bypass", real_ip_status == 429, f"status={real_ip_status}")
    finally:
        psql("grant execute on function public.consume_project_tracking_limit(text, text, integer, integer) to postgres, service_role;")
        if project_id:
            psql(
                f"""
                delete from public.project_tracking_links where project_id = {project_id};
                delete from public.project_public_profiles where project_id = {project_id};
                delete from public.project_updates where project_id = {project_id};
                delete from public.project_milestones where project_id = {project_id};
                delete from public.projects where id = {project_id};
                delete from public.leads where name = '{marker}-lead';
                """
            )
        if user_id:
            psql(
                f"""
                delete from public.account_lifecycle_audit where target_user_id = '{user_id}';
                delete from public.invite_password_ready where user_id = '{user_id}';
                delete from public.profiles where id = '{user_id}';
                """
            )
            call(
                "DELETE",
                API + f"/auth/v1/admin/users/{user_id}",
                {"apikey": SERVICE, "Authorization": f"Bearer {SERVICE}"},
            )
        psql("delete from public.project_tracking_rate_limits;")

    failed = [name for name, passed, _ in results if not passed]
    print(f"HTTP {len(results) - len(failed)}/{len(results)}")
    return 1 if failed or len(results) < 21 else 0


if __name__ == "__main__":
    raise SystemExit(main())
