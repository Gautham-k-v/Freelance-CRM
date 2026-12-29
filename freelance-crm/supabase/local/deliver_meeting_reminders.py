#!/usr/bin/env python3
"""Invoke the local meeting reminder worker.

This is an explicitly invoked local worker. It does not activate hosted cron,
email, or push delivery.
"""
from __future__ import annotations

import json
import urllib.request
from pathlib import Path

APP = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm")


def env_value(path, key):
    for line in Path(path).read_text().splitlines():
        if line.startswith(key + "="):
            return line.split("=", 1)[1].strip()
    raise SystemExit("missing " + key)


def main() -> int:
    service = env_value(APP / "supabase/functions/.env.local", "SUPABASE_SERVICE_ROLE_KEY")
    request = urllib.request.Request(
        "http://127.0.0.1:54321/rest/v1/rpc/deliver_meeting_reminders",
        data=b"{}",
        headers={
            "apikey": service,
            "Authorization": f"Bearer {service}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        delivered = json.loads(response.read().decode() or "0")
    print(json.dumps({"delivered": delivered}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
