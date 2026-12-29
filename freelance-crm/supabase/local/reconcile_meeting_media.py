#!/usr/bin/env python3
"""Retry pending LiveKit administration commands for working-local.

Reads gitignored local secrets. Does not print tokens, keys, or meeting titles.
Missing rooms or participants are treated as already reconciled.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ENV_PATH = ROOT / "supabase" / "local" / "livekit.local.env"
FUNCTIONS_ENV = ROOT / "supabase" / "functions" / ".env.local"


def load_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not path.exists():
        return values
    for line in path.read_text().splitlines():
        trimmed = line.strip()
        if not trimmed or trimmed.startswith("#") or "=" not in trimmed:
            continue
        key, value = trimmed.split("=", 1)
        values[key] = value
    return values


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def livekit_admin_token(api_key: str, api_secret: str, room: str = "") -> str:
    header = b64url(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
    now = int(time.time())
    video = {"roomAdmin": True, "roomCreate": True, "roomList": True}
    if room:
        video["room"] = room
    payload = b64url(json.dumps({
        "iss": api_key,
        "nbf": now - 10,
        "exp": now + 60,
        "video": video,
    }, separators=(",", ":")).encode())
    signature = b64url(hmac.new(api_secret.encode(), f"{header}.{payload}".encode(), hashlib.sha256).digest())
    return f"{header}.{payload}.{signature}"


def request_json(url: str, payload: dict | None, headers: dict[str, str]) -> object:
    body = None if payload is None else json.dumps(payload).encode()
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    with urllib.request.urlopen(req, timeout=0.4) as response:
        raw = response.read().decode()
        return json.loads(raw) if raw else {}


def livekit_admin_request(url: str, payload: dict, headers: dict[str, str]) -> None:
    body = json.dumps(payload).encode()
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=0.4) as response:
            response.read()
    except urllib.error.HTTPError as error:
        detail = error.read().decode() if error.fp else ""
        if error.code == 404 and ("not_found" in detail or "does not exist" in detail):
            return
        raise


def main() -> int:
    livekit = load_env(ENV_PATH)
    functions = load_env(FUNCTIONS_ENV)
    supabase_url = functions.get("SUPABASE_URL", "http://127.0.0.1:54321")
    service_key = functions.get("SUPABASE_SERVICE_ROLE_KEY", "")
    livekit_url = (
        livekit.get("LIVEKIT_ADMIN_URL")
        or "http://127.0.0.1:17890"
    ).rstrip("/")
    api_key = livekit.get("LIVEKIT_API_KEY", "")
    api_secret = livekit.get("LIVEKIT_API_SECRET", "")
    if not service_key or not api_key or not api_secret:
        raise SystemExit("Local meeting media reconciliation is not configured.")

    headers = {
        "apikey": service_key,
        "Authorization": f"Bearer {service_key}",
        "Content-Type": "application/json",
    }
    request_json(
        f"{supabase_url}/rest/v1/rpc/touch_meeting_media_heartbeat",
        {"p_role": "worker"},
        headers,
    )
    pending = request_json(
        f"{supabase_url}/rest/v1/rpc/list_pending_meeting_media_commands",
        {"p_limit": 20},
        headers,
    )
    if not isinstance(pending, list):
        pending = []

    confirmed = 0
    failed = 0
    for command in pending:
        command_id = command.get("id")
        room = command.get("room_name")
        command_type = command.get("command_type")
        identity = command.get("target_identity")
        if not command_id or not room:
            continue
        request_json(
            f"{supabase_url}/rest/v1/rpc/mark_meeting_media_command",
            {"p_command_id": command_id, "p_status": "pending", "p_error": None},
            headers,
        )
        try:
            admin_headers = {
                "Authorization": f"Bearer {livekit_admin_token(api_key, api_secret, room)}",
                "Content-Type": "application/json",
            }
            if command_type == "delete_room":
                livekit_admin_request(f"{livekit_url}/twirp/livekit.RoomService/DeleteRoom", {"room": room}, admin_headers)
            elif command_type == "remove_participant" and identity:
                livekit_admin_request(
                    f"{livekit_url}/twirp/livekit.RoomService/RemoveParticipant",
                    {"room": room, "identity": identity, "revokeTokenTs": int(time.time())},
                    admin_headers,
                )
            else:
                raise RuntimeError("unsupported command")
            request_json(
                f"{supabase_url}/rest/v1/rpc/mark_meeting_media_command",
                {"p_command_id": command_id, "p_status": "confirmed", "p_error": None},
                headers,
            )
            confirmed += 1
        except (urllib.error.URLError, urllib.error.HTTPError, RuntimeError, TimeoutError):
            request_json(
                f"{supabase_url}/rest/v1/rpc/mark_meeting_media_command",
                {"p_command_id": command_id, "p_status": "failed", "p_error": "Media administration failed."},
                headers,
            )
            failed += 1

    open_rooms = request_json(
        f"{supabase_url}/rest/v1/rpc/list_open_meeting_rooms",
        {},
        headers,
    )
    allowed_rows = request_json(
        f"{supabase_url}/rest/v1/rpc/list_allowed_meeting_identities",
        {},
        headers,
    )
    open_names = {
        row.get("room_name")
        for row in (open_rooms if isinstance(open_rooms, list) else [])
        if row.get("room_name")
    }
    allowed = {}
    for row in allowed_rows if isinstance(allowed_rows, list) else []:
        room_name = row.get("room_name")
        identity = row.get("livekit_identity")
        if room_name and identity:
            allowed.setdefault(room_name, set()).add(identity)

    for room in open_names:
        try:
            admin_headers = {
                "Authorization": f"Bearer {livekit_admin_token(api_key, api_secret, room)}",
                "Content-Type": "application/json",
            }
            listed = request_json(
                f"{livekit_url}/twirp/livekit.RoomService/ListParticipants",
                {"room": room},
                admin_headers,
            )
            participants = listed.get("participants") if isinstance(listed, dict) else []
            permitted = allowed.get(room, set())
            for participant in participants or []:
                identity = participant.get("identity")
                if not identity or identity in permitted:
                    continue
                livekit_admin_request(
                    f"{livekit_url}/twirp/livekit.RoomService/RemoveParticipant",
                    {"room": room, "identity": identity, "revokeTokenTs": int(time.time())},
                    admin_headers,
                )
                confirmed += 1
        except (urllib.error.URLError, urllib.error.HTTPError, RuntimeError, TimeoutError, AttributeError):
            failed += 1

    try:
        list_headers = {
            "Authorization": f"Bearer {livekit_admin_token(api_key, api_secret)}",
            "Content-Type": "application/json",
        }
        listed_rooms = request_json(
            f"{livekit_url}/twirp/livekit.RoomService/ListRooms",
            {},
            list_headers,
        )
        for room in (listed_rooms.get("rooms") if isinstance(listed_rooms, dict) else []) or []:
            name = room.get("name")
            if not name or not str(name).startswith("mtg_") or name in open_names:
                continue
            livekit_admin_request(
                f"{livekit_url}/twirp/livekit.RoomService/DeleteRoom",
                {"room": name},
                {
                    "Authorization": f"Bearer {livekit_admin_token(api_key, api_secret, name)}",
                    "Content-Type": "application/json",
                },
            )
            confirmed += 1
    except (urllib.error.URLError, urllib.error.HTTPError, RuntimeError, TimeoutError, AttributeError):
        failed += 1

    if failed == 0:
        request_json(
            f"{supabase_url}/rest/v1/rpc/mark_meeting_media_reconcile_success",
            {"p_role": "worker"},
            headers,
        )

    print(f"confirmed={confirmed} failed={failed} examined={len(pending)}")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
