#!/usr/bin/env bash
set -euo pipefail

NOTIFY_BIN="${NOTIFY_BIN:-}"

dev="${SMARTD_DEVICE:-unknown device}"
failtype="${SMARTD_FAILTYPE:-Alert}"
msg="${SMARTD_MESSAGE:-SMART issue detected}"

full_msg="Disk ${dev} (${failtype}): ${msg}"

if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
	if ! "$NOTIFY_BIN" "$full_msg" "rotating_light"; then
		echo "WARN: [smartd-notify] Notification handler '$NOTIFY_BIN' failed." >&2
	fi
fi
