#!/usr/bin/env python3
"""Remove dedicated Phase 9 fixtures only. Does not print secrets."""
from __future__ import annotations

import json
import os
import subprocess
import urllib.error
import urllib.request
from pathlib import Path

EVID = Path("/Users/gautham/FreelanceCRM-working-local-rehearsals/auth_p9_20261225T090000Z")
APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")
API = "http://127.0.0.1:54321"
PSQL = ["docker", "exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1"]


def env_value(path, key):
    for line in Path(path).read_text().splitlines():
        if line.startswith(key + "="):
            return line.split("=", 1)[1].strip()
    raise SystemExit("missing " + key)


SERVICE = env_value(APP / "supabase/functions/.env.local", "SUPABASE_SERVICE_ROLE_KEY")


def psql(sql):
    return subprocess.check_output(PSQL + ["-qAt", "-c", sql], text=True).strip()


def call(method, url, headers):
    req = urllib.request.Request(url, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req) as resp:
            return resp.status
    except urllib.error.HTTPError as exc:
        return exc.code


def main():
    users = psql("SELECT id||'|'||email FROM auth.users WHERE email LIKE 'phase9.%' ORDER BY email;")
    deleted = []
    for line in [row for row in users.splitlines() if row]:
        user_id, email = line.split("|", 1)
        status = call(
            "DELETE",
            f"{API}/auth/v1/admin/users/{user_id}",
            {"Authorization": f"Bearer {SERVICE}", "apikey": SERVICE},
        )
        deleted.append({"email": email, "status": status})

    remaining = {
        "phase9_users": psql("SELECT count(*) FROM auth.users WHERE email LIKE 'phase9.%';"),
        "auth_users": psql("SELECT count(*) FROM auth.users;"),
        "profiles": psql("SELECT count(*) FROM public.profiles;"),
        "clients": psql("SELECT count(*) FROM public.clients;"),
        "employees": psql("SELECT count(*) FROM public.employees;"),
        "employers": psql("SELECT count(*) FROM public.employers;"),
        "pending_outbox": psql("SELECT count(*) FROM public.email_outbox WHERE status='pending';"),
        "known_mismatch": psql(
            """
            SELECT count(*) FROM public.projects p
            JOIN public.leads l ON l.id = p.lead_id
            WHERE l.client_user_id IS NOT NULL
              AND p.client_user_id IS DISTINCT FROM l.client_user_id;
            """
        ),
        "business_emails": psql(
            "SELECT count(*) FROM auth.users WHERE email IN ('bootcampmaterial9@gmail.com','theplanethack54@gmail.com','codextech2025@gmail.com');"
        ),
        "deleted_count": len(deleted),
    }
    path = EVID / "cleanup.json"
    path.write_text(json.dumps(remaining, indent=2) + "\n")
    os.chmod(path, 0o600)
    print(json.dumps(remaining))


if __name__ == "__main__":
    main()
