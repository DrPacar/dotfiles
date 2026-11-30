#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Immich: Autonomous Watchdog, HTTP Probe & Unit Recovery
# =============================================================================

: "${IMMICH_LOCAL_URL:?IMMICH_LOCAL_URL environment variable is required}"
: "${IMMICH_ML_URL:=http://127.0.0.1:3003}"
: "${IMMICH_ML_ENABLED:=1}"
FAILURE_THRESHOLD="${FAILURE_THRESHOLD:-3}"
NOTIFY_BIN="${NOTIFY_BIN:-}"

STATE_DIR="/run/immich-watchdog"
ALERTED_FILE="${STATE_DIR}/alerted"

UNITS=(
	"redis-immich.service"
	"immich-server.service"
)
if [ "$IMMICH_ML_ENABLED" = "1" ]; then
	UNITS+=("immich-machine-learning.service")
fi

send_alert() {
	local msg="$1"
	local tag="${2:-warning}"
	if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
		if ! "$NOTIFY_BIN" "$msg" "$tag"; then
			echo "WARN: [immich-watchdog] Notification handler '$NOTIFY_BIN' failed." >&2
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

probe_http_endpoint() {
	local label="$1"
	local url="$2"
	local expected="$3"
	local unit="$4"
	local key="$5"
	local fail_file="${STATE_DIR}/${key}_fails"

	if ! systemctl is-active --quiet "$unit"; then
		return 0
	fi

	local body
	body=$(curl --connect-timeout 3 -m 5 -fsS "$url" 2>/dev/null || true)
	if [ -n "$body" ] && printf '%s' "$body" | grep -q "$expected"; then
		rm -f "$fail_file"
		return 0
	fi

	local fails=0
	if [ -f "$fail_file" ]; then
		fails=$(tr -d '[:space:]' <"$fail_file" 2>/dev/null || echo 0)
	fi
	if ! [[ $fails =~ ^[0-9]+$ ]]; then
		fails=0
	fi
	fails=$((fails + 1))
	echo "$fails" >"$fail_file"

	if [ "$fails" -ge "$FAILURE_THRESHOLD" ]; then
		echo "WARN: [immich-watchdog] ${label} probe failed ${fails} consecutive times (${url}). Restarting ${unit}..." >&2
		rm -f "$fail_file"
		send_alert_once "Immich: ${label} unresponsive after ${fails} checks. Restarting ${unit}." "rotating_light"
		systemctl restart "$unit"
	else
		echo "INFO: [immich-watchdog] ${label} probe failed (attempt ${fails}/${FAILURE_THRESHOLD})."
	fi
	return 1
}

mkdir -p "$STATE_DIR"

for u in "${UNITS[@]}"; do
	if systemctl is-failed --quiet "$u"; then
		echo "WARN: [immich-watchdog] $u is in failed state. Resetting and starting..." >&2
		send_alert_once "Immich: Unit ${u} entered failed state. Resetting and starting." "rotating_light"
		systemctl reset-failed "$u"
		systemctl start "$u"
		exit 0
	fi
done

all_healthy=1
if ! probe_http_endpoint "Server API" "${IMMICH_LOCAL_URL}/api/server/ping" '"pong"' "immich-server.service" "server"; then
	all_healthy=0
fi

if [ "$IMMICH_ML_ENABLED" = "1" ]; then
	if ! probe_http_endpoint "Machine Learning" "${IMMICH_ML_URL}/ping" "pong" "immich-machine-learning.service" "ml"; then
		all_healthy=0
	fi
fi

if [ "$all_healthy" -eq 1 ] && [ -f "$ALERTED_FILE" ]; then
	rm -f "$ALERTED_FILE"
	send_alert "Immich: Server, machine-learning, and Redis are operational again." "white_check_mark"
fi
