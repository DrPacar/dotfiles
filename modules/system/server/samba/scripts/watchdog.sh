#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Samba: Autonomous Watchdog, Listener Probe & Unit Recovery
# =============================================================================

: "${SMB_PORT:=445}"
: "${SMB_WSDD_ENABLED:=1}"
: "${SMB_NMBD_ENABLED:=0}"
FAILURE_THRESHOLD="${FAILURE_THRESHOLD:-3}"
NOTIFY_BIN="${NOTIFY_BIN:-}"

STATE_DIR="/run/samba-watchdog"
FAIL_FILE="${STATE_DIR}/probe_fails"
ALERTED_FILE="${STATE_DIR}/alerted"

UNITS=("samba-smbd.service")
if [ "$SMB_WSDD_ENABLED" = "1" ]; then
	UNITS+=("samba-wsdd.service")
fi
if [ "$SMB_NMBD_ENABLED" = "1" ]; then
	UNITS+=("samba-nmbd.service")
fi

send_alert() {
	local msg="$1"
	local tag="${2:-warning}"
	if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
		if ! "$NOTIFY_BIN" "$msg" "$tag"; then
			echo "WARN: [samba-watchdog] Notification handler '$NOTIFY_BIN' failed." >&2
		fi
	fi
}

send_alert_once() {
	local msg="$1"
	local tag="${2:-warning}"
	if [ ! -f "$ALERTED_FILE" ]; then
		touch "$ALERTED_FILE"
		send_alert "$msg" "$tag"
	fi
}

mkdir -p "$STATE_DIR"

for u in "${UNITS[@]}"; do
	if systemctl is-failed --quiet "$u"; then
		echo "WARN: [samba-watchdog] ${u} is in failed state. Resetting and starting..." >&2
		send_alert_once "Samba: Unit ${u} entered failed state. Resetting and starting." "rotating_light"
		systemctl reset-failed "$u"
		systemctl start "$u"
		exit 0
	fi
done

if ! systemctl is-active --quiet samba-smbd.service; then
	echo "INFO: [samba-watchdog] samba-smbd.service is not active; skipping probe."
	exit 0
fi

probe_ok=0
if ss -H -ltn "sport = :${SMB_PORT}" | grep -q . && smbstatus -p >/dev/null 2>&1; then
	probe_ok=1
fi

if [ "$probe_ok" -eq 1 ]; then
	rm -f "$FAIL_FILE"
	if [ -f "$ALERTED_FILE" ]; then
		rm -f "$ALERTED_FILE"
		send_alert "Samba: File server recovered and listening on port ${SMB_PORT}." "white_check_mark"
	fi
	exit 0
fi

fails=0
if [ -f "$FAIL_FILE" ]; then
	fails=$(tr -d '[:space:]' <"$FAIL_FILE" 2>/dev/null || echo 0)
fi
if ! [[ $fails =~ ^[0-9]+$ ]]; then
	fails=0
fi
fails=$((fails + 1))
echo "$fails" >"$FAIL_FILE"

if [ "$fails" -ge "$FAILURE_THRESHOLD" ]; then
	echo "WARN: [samba-watchdog] SMB probe failed ${fails} consecutive times. Restarting samba-smbd.service..." >&2
	rm -f "$FAIL_FILE"
	send_alert_once "Samba: SMB listener/status probe failed ${fails} times. Restarting samba-smbd.service." "rotating_light"
	systemctl restart samba-smbd.service
else
	echo "INFO: [samba-watchdog] SMB probe failed (attempt ${fails}/${FAILURE_THRESHOLD})."
fi
