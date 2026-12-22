"""Forward ntfy messages to Bark.

Streams the configured ntfy topics and pushes every message to all Bark device
keys. The position (last message time plus the ids seen at that second) is kept
in $STATE_DIRECTORY, so a restart resumes where it stopped without losing or
repeating messages; ntfy's cache bounds how far back that can reach.

Environment: NTFY_URL, NTFY_TOPICS (comma separated), BARK_URL, optional NTFY_USER.
Credentials:  bark-device-keys, optional ntfy-password.
"""

import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

NTFY_URL = os.environ["NTFY_URL"].rstrip("/")
TOPICS = os.environ["NTFY_TOPICS"]
BARK_URL = os.environ["BARK_URL"].rstrip("/")
NTFY_USER = os.environ.get("NTFY_USER", "")
CREDENTIALS = Path(os.environ["CREDENTIALS_DIRECTORY"])
STATE_FILE = Path(os.environ["STATE_DIRECTORY"]) / "position.json"

# ntfy sends a keepalive every 45s; anything much longer means a dead stream
READ_TIMEOUT = 120
# Messages older than this when they arrive (catch-up after downtime) are delivered silently
STALE_AFTER = 600
PUSH_ATTEMPTS = 4

# Same meaning as the ntfy apps: 1-2 quiet, 3 normal, 4-5 break through Focus.
# "critical" (ignores the mute switch) is deliberately not used for automated alerts.
LEVELS = {1: "passive", 2: "passive", 3: "active", 4: "timeSensitive", 5: "timeSensitive"}

# ntfy shows tags that are emoji short codes as emoji in front of the title.
# Covers the tags this server's services publish; unknown tags are left out.
EMOJI = {
    "+1": "👍",
    "arrow_down": "⬇️",
    "bangbang": "‼️",
    "bell": "🔔",
    "boom": "💥",
    "clapper": "🎬",
    "exclamation": "❗",
    "fire": "🔥",
    "floppy_disk": "💾",
    "green_circle": "🟢",
    "hourglass": "⏳",
    "inbox_tray": "📥",
    "information_source": "ℹ️",
    "movie_camera": "🎥",
    "no_entry": "⛔",
    "package": "📦",
    "recycle": "♻️",
    "red_circle": "🔴",
    "rotating_light": "🚨",
    "skull": "💀",
    "sos": "🆘",
    "tada": "🎉",
    "tv": "📺",
    "warning": "⚠️",
    "white_check_mark": "✅",
    "wrench": "🔧",
    "x": "❌",
}


class BarkUnavailable(Exception):
    """bark-server could not be reached; the message stays unconfirmed."""


def log(msg: str) -> None:
    print(msg, file=sys.stderr, flush=True)


def read_device_keys() -> list[str]:
    keys = []
    for line in (CREDENTIALS / "bark-device-keys").read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        keys.extend(k.strip() for k in line.split(",") if k.strip())
    return keys


def ntfy_auth_header() -> dict[str, str]:
    if not NTFY_USER:
        return {}
    password = (CREDENTIALS / "ntfy-password").read_text().strip()
    token = base64.b64encode(f"{NTFY_USER}:{password}".encode()).decode()
    return {"Authorization": f"Basic {token}"}


def load_position() -> tuple[int, set[str]]:
    try:
        data = json.loads(STATE_FILE.read_text())
        return int(data["time"]), set(data["ids"])
    except (OSError, ValueError, KeyError, TypeError):
        # First start: only what arrives from now on
        return int(time.time()), set()


def save_position(ts: int, ids: set[str]) -> None:
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps({"time": ts, "ids": sorted(ids)}))
    tmp.replace(STATE_FILE)


def to_bark(msg: dict) -> dict:
    topic = msg["topic"]
    title = msg.get("title") or topic
    emoji = "".join(EMOJI[t] for t in msg.get("tags", []) if t in EMOJI)
    if emoji:
        title = f"{emoji} {title}"

    level = LEVELS.get(msg.get("priority", 3), "active")
    if time.time() - msg["time"] > STALE_AFTER:
        level = "passive"

    payload = {
        "title": title,
        "body": msg.get("message") or "",
        "group": topic,
        "level": level,
    }
    if msg.get("click"):
        payload["url"] = msg["click"]
    elif msg.get("attachment", {}).get("url"):
        payload["url"] = msg["attachment"]["url"]
    if msg.get("icon"):
        payload["icon"] = msg["icon"]
    return payload


def push(payload: dict, keys: list[str]) -> None:
    body = json.dumps({**payload, "device_keys": keys}).encode()
    for attempt in range(1, PUSH_ATTEMPTS + 1):
        req = urllib.request.Request(
            f"{BARK_URL}/push",
            data=body,
            headers={"Content-Type": "application/json; charset=utf-8"},
        )
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                results = json.load(resp).get("data") or []
        except (urllib.error.URLError, OSError, ValueError) as exc:
            if attempt == PUSH_ATTEMPTS:
                raise BarkUnavailable(exc) from exc
            time.sleep(2**attempt)
            continue

        failed = [r for r in results if r.get("code") != 200]
        for r in failed:
            key = str(r.get("device_key", ""))
            log(f"device {key[:4]}…: push failed ({r.get('code')}): {r.get('message', '')}")
        if len(failed) < len(results):
            log(f"forwarded [{payload['group']}] {payload['title']}")
        return


def stream(keys: list[str]) -> None:
    since, seen = load_position()
    url = f"{NTFY_URL}/{TOPICS}/json?since={since}"
    req = urllib.request.Request(url, headers=ntfy_auth_header())
    with urllib.request.urlopen(req, timeout=READ_TIMEOUT) as resp:
        log(f"subscribed to {TOPICS} since {since}")
        for raw in resp:
            if not raw.strip():
                continue
            msg = json.loads(raw)
            if msg.get("event") != "message" or msg["id"] in seen:
                continue
            push(to_bark(msg), keys)
            if msg["time"] > since:
                since, seen = msg["time"], set()
            seen.add(msg["id"])
            save_position(since, seen)


def main() -> None:
    keys = read_device_keys()
    if not keys:
        log("no Bark device keys configured")
        sys.exit(1)
    log(f"forwarding {TOPICS} to {len(keys)} device(s)")

    backoff = 1
    while True:
        started = time.monotonic()
        try:
            stream(keys)
            log("ntfy closed the stream")
        except BarkUnavailable as exc:
            # Position was not advanced: the message is retried after reconnecting
            log(f"bark-server unreachable, retrying: {exc}")
        except urllib.error.HTTPError as exc:
            log(f"ntfy refused the subscription: HTTP {exc.code}")
        except (urllib.error.URLError, OSError, ValueError) as exc:
            log(f"ntfy stream interrupted: {exc}")
        # A stream that lived a while was healthy: reconnect fast again
        backoff = 1 if time.monotonic() - started > 60 else min(backoff * 2, 60)
        time.sleep(backoff)


if __name__ == "__main__":
    main()
