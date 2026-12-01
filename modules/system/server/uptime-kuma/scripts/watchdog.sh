#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Uptime Kuma: Autonomous Watchdog, HTTP Probe & Unit Recovery
# =============================================================================

: "${KUMA_LOCAL_URL:=http://127.0.0.1:3001}"
FAILURE_THRESHOLD="${FAILURE_THRESHOLD:-3}"
NOTIFY_BIN="${NOTIFY_BIN:-}"

STATE_DIR="/run/uptime-kuma-watchdog"
FAIL_FILE="${STATE_DIR}/probe_fails"
ALERTED_FILE="${STATE_DIR}/alerted"
UNIT="uptime-kuma.service"

send_alert() {
	local msg="$1"
	local tag="${2:-warning}"
	if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
		if ! "$NOTIFY_BIN" "$msg" "$tag"; then
			echo "WARN: [uptime-kuma-watchdog] Notification handler '$NOTIFY_BIN' failed." >&2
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

if systemctl is-failed --quiet "$UNIT"; then
	echo "WARN: [uptime-kuma-watchdog] ${UNIT} is in failed state. Resetting and starting..." >&2
	send_alert_once "Uptime Kuma: Unit ${UNIT} entered failed state. Resetting and starting." "rotating_light"
	systemctl reset-failed "$UNIT"
	systemctl start "$UNIT"
	exit 0
fi

if ! systemctl is-active --quiet "$UNIT"; then
	echo "INFO: [uptime-kuma-watchdog] ${UNIT} is not active; skipping probe."
	exit 0
fi

probe_ok=0
body=$(curl --connect-timeout 3 -m 5 -fsS "${KUMA_LOCAL_URL}/api/entry-page" 2>/dev/null || true)
if [ -n "$body" ] && printf '%s' "$body" | grep -q '"type"'; then
	probe_ok=1
fi

if [ "$probe_ok" -eq 1 ]; then
	rm -f "$FAIL_FILE"
	if [ -f "$ALERTED_FILE" ]; then
		rm -f "$ALERTED_FILE"
		send_alert "Uptime Kuma: Service recovered and responding on ${KUMA_LOCAL_URL}." "white_check_mark"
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
	echo "WARN: [uptime-kuma-watchdog] HTTP probe failed ${fails} consecutive times. Restarting ${UNIT}..." >&2
	rm -f "$FAIL_FILE"
	send_alert_once "Uptime Kuma: Web API unresponsive after ${fails} probes. Restarting ${UNIT}." "rotating_light"
	systemctl restart "$UNIT"
else
	echo "INFO: [uptime-kuma-watchdog] HTTP probe failed (attempt ${fails}/${FAILURE_THRESHOLD})."
fi
