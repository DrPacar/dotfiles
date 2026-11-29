#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Paperless-ngx: Autonomous Watchdog, HTTP Probe & Unit Recovery
# =============================================================================

: "${PAPERLESS_LOCAL_URL:?PAPERLESS_LOCAL_URL environment variable is required}"
: "${PAPERLESS_OFFICE_ENABLED:=0}"
FAILURE_THRESHOLD="${FAILURE_THRESHOLD:-3}"
NOTIFY_BIN="${NOTIFY_BIN:-}"

STATE_DIR="/run/paperless-watchdog"
FAIL_FILE="${STATE_DIR}/web_fails"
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

if ! systemctl is-active --quiet paperless-web.service; then
	exit 0
fi

http_code=$(curl --connect-timeout 3 -m 5 -sS -o /dev/null -w "%{http_code}" "${PAPERLESS_LOCAL_URL}/" || echo "000")
if [ "$http_code" = "200" ] || [ "$http_code" = "302" ]; then
	rm -f "$FAIL_FILE"
	if [ -f "$ALERTED_FILE" ]; then
		rm -f "$ALERTED_FILE"
		send_alert "Paperless: Web interface and services operational again." "white_check_mark"
	fi
	exit 0
fi

FAILS=0
if [ -f "$FAIL_FILE" ]; then
	FAILS=$(tr -d '[:space:]' <"$FAIL_FILE" 2>/dev/null || echo 0)
fi
if ! [[ $FAILS =~ ^[0-9]+$ ]]; then
	FAILS=0
fi
FAILS=$((FAILS + 1))
echo "$FAILS" >"$FAIL_FILE"

if [ "$FAILS" -ge "$FAILURE_THRESHOLD" ]; then
	echo "WARN: [paperless-watchdog] Web probe failed $FAILS consecutive times (${PAPERLESS_LOCAL_URL}/ -> HTTP ${http_code}). Restarting paperless-web..." >&2
	rm -f "$FAIL_FILE"
	send_alert_once "Paperless: Web UI unresponsive after ${FAILS} checks (HTTP ${http_code}). Restarting paperless-web.service." "rotating_light"
	systemctl restart paperless-web.service
else
	echo "INFO: [paperless-watchdog] Web probe returned HTTP ${http_code} (attempt $FAILS/$FAILURE_THRESHOLD)."
fi
