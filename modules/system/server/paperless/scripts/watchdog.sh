#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Paperless-ngx: Autonomous Watchdog, HTTP Probe & Unit Recovery
# =============================================================================

: "${PAPERLESS_LOCAL_URL:?PAPERLESS_LOCAL_URL environment variable is required}"
: "${PAPERLESS_OFFICE_ENABLED:=0}"
: "${PAPERLESS_TIKA_URL:=http://127.0.0.1:9998}"
: "${PAPERLESS_GOTENBERG_URL:=http://127.0.0.1:28982}"
FAILURE_THRESHOLD="${FAILURE_THRESHOLD:-3}"
NOTIFY_BIN="${NOTIFY_BIN:-}"

STATE_DIR="/run/paperless-watchdog"
ALERTED_FILE="${STATE_DIR}/alerted"

UNITS=(
	"redis-paperless.service"
	"paperless-scheduler.service"
	"paperless-task-queue.service"
	"paperless-consumer.service"
	"paperless-web.service"
)
if [ "$PAPERLESS_OFFICE_ENABLED" = "1" ]; then
	UNITS+=("tika.service" "gotenberg.service")
fi

send_alert() {
	local msg="$1"
	local tag="${2:-warning}"
	if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
		if ! "$NOTIFY_BIN" "$msg" "$tag"; then
			echo "WARN: [paperless-watchdog] Notification handler '$NOTIFY_BIN' failed." >&2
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

is_accepted_http() {
	local code="$1"
	local accepted="$2"
	local candidate
	for candidate in $accepted; do
		if [ "$code" = "$candidate" ]; then
			return 0
		fi
	done
	return 1
}

probe_http_endpoint() {
	local label="$1"
	local url="$2"
	local unit="$3"
	local key="$4"
	local accepted="${5:-200}"
	local fail_file="${STATE_DIR}/${key}_fails"

	if ! systemctl is-active --quiet "$unit"; then
		return 0
	fi

	local http_code
	http_code=$(curl --connect-timeout 3 -m 5 -sS -o /dev/null -w "%{http_code}" "$url" || echo "000")
	if is_accepted_http "$http_code" "$accepted"; then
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
		echo "WARN: [paperless-watchdog] ${label} probe failed ${fails} consecutive times (${url} -> HTTP ${http_code}). Restarting ${unit}..." >&2
		rm -f "$fail_file"
		send_alert_once "Paperless: ${label} unresponsive after ${fails} checks (HTTP ${http_code}). Restarting ${unit}." "rotating_light"
		systemctl restart "$unit"
	else
		echo "INFO: [paperless-watchdog] ${label} probe returned HTTP ${http_code} (attempt ${fails}/${FAILURE_THRESHOLD})."
	fi
	return 1
}

mkdir -p "$STATE_DIR"

for u in "${UNITS[@]}"; do
	if systemctl is-failed --quiet "$u"; then
		echo "WARN: [paperless-watchdog] $u is in failed state. Resetting and starting..." >&2
		send_alert_once "Paperless: Unit ${u} entered failed state. Resetting and starting." "rotating_light"
		systemctl reset-failed "$u"
		systemctl start "$u"
		exit 0
	fi
done

all_healthy=1
if ! probe_http_endpoint "Web UI" "${PAPERLESS_LOCAL_URL}/" "paperless-web.service" "web" "200 302"; then
	all_healthy=0
fi

if [ "$PAPERLESS_OFFICE_ENABLED" = "1" ]; then
	if ! probe_http_endpoint "Apache Tika" "${PAPERLESS_TIKA_URL}/tika" "tika.service" "tika" "200"; then
		all_healthy=0
	fi
	if ! probe_http_endpoint "Gotenberg" "${PAPERLESS_GOTENBERG_URL}/health" "gotenberg.service" "gotenberg" "200"; then
		all_healthy=0
	fi
fi

if [ "$all_healthy" -eq 1 ] && [ -f "$ALERTED_FILE" ]; then
	rm -f "$ALERTED_FILE"
	send_alert "Paperless: Web interface, Office parsers, and services operational again." "white_check_mark"
fi
