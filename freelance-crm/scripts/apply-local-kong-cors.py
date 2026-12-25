#!/usr/bin/env python3
"""Reapply the working-local Kong CORS allowlist for invitation functions.

Local Kong is DB-less. A normal Kong or Supabase restart can regenerate
kong.yml and restore the default wildcard CORS plugin. This script patches
only the functions-v1 CORS plugin on the running local Kong container.
It never contacts hosted Supabase.
"""

from __future__ import annotations

import subprocess
import sys
import time
import urllib.error
import urllib.request

CONTAINER = "supabase_kong_freelance-crm-local"
KONG_YML = "/home/kong/kong.yml"
APPROVED = "http://127.0.0.1:5173"
UNAPPROVED = "https://evil.example"
CORS_BLOCK = """      - name: cors
        config:
          origins:
            - http://127.0.0.1:5173
            - http://localhost:5173
          methods:
            - POST
            - OPTIONS
          headers:
            - Authorization
            - apikey
            - Content-Type
            - x-client-info
          credentials: false
          preflight_continue: false
"""


def run(args: list[str], input_text: str | None = None) -> str:
    result = subprocess.run(args, input=input_text, text=True, capture_output=True)
    if result.returncode != 0:
        raise SystemExit(result.stderr.strip() or result.stdout.strip() or "command failed")
    return result.stdout


def current_kong_yml() -> str:
    return run(["docker", "exec", CONTAINER, "cat", KONG_YML])


def patch_functions_cors(text: str) -> str:
    marker = "  - name: functions-v1\n"
    start = text.find(marker)
    if start < 0:
        raise SystemExit("functions-v1 route was not found in local kong.yml")
    next_service = text.find("\n  - name: ", start + len(marker))
    block = text[start:] if next_service < 0 else text[start:next_service]
    cors_start = block.find("      - name: cors\n")
    if cors_start < 0:
        raise SystemExit("functions-v1 CORS plugin was not found")
    after = block[cors_start + len("      - name: cors\n") :]
    next_plugin = after.find("\n      - name: ")
    cors_end = len(block) if next_plugin < 0 else cors_start + len("      - name: cors\n") + next_plugin + 1
    patched_block = block[:cors_start] + CORS_BLOCK + block[cors_end:]
    if next_service < 0:
        return text[:start] + patched_block
    return text[:start] + patched_block + text[next_service:]


def write_kong_yml(text: str) -> None:
    run(["docker", "exec", "-i", CONTAINER, "sh", "-c", f"cat > {KONG_YML} && chmod 644 {KONG_YML} && chown kong:kong {KONG_YML}"], text)


def reload_kong() -> None:
    run(["docker", "exec", CONTAINER, "kong", "reload"])


def options_acao(origin: str) -> str | None:
    request = urllib.request.Request(
        "http://127.0.0.1:54321/functions/v1/create-client",
        method="OPTIONS",
        headers={
            "Origin": origin,
            "Access-Control-Request-Method": "POST",
        },
    )
    try:
        with urllib.request.urlopen(request) as response:
            return response.headers.get("Access-Control-Allow-Origin")
    except urllib.error.HTTPError as error:
        return error.headers.get("Access-Control-Allow-Origin")


def wait_for_allowlist() -> None:
    for _ in range(15):
        approved = options_acao(APPROVED)
        rejected = options_acao(UNAPPROVED)
        if approved == APPROVED and rejected in (None, ""):
            return
        time.sleep(1)
    raise SystemExit("Local Kong CORS allowlist was not applied.")


def main() -> int:
    identity = run(["docker", "inspect", "-f", "{{.Name}} {{.State.Status}}", CONTAINER]).strip()
    if "supabase_kong_freelance-crm-local" not in identity or "running" not in identity:
        raise SystemExit("Working-local Kong is not running.")
    original = current_kong_yml()
    patched = patch_functions_cors(original)
    if patched != original:
        write_kong_yml(patched)
        reload_kong()
    wait_for_allowlist()
    print("LOCAL KONG CORS ALLOWLIST APPLIED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
