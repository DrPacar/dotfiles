#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# PostgreSQL: Autonomous Watchdog, Query Probe & Unit Recovery
# =============================================================================

: "${PG_PORT:=5432}"
: "${PG_SOCKET_DIR:=/run/postgresql}"
FAILURE_THRESHOLD="${FAILURE_THRESHOLD:-3}"
NOTIFY_BIN="${NOTIFY_BIN:-}"

STATE_DIR="/run/postgres-watchdog"
FAIL_FILE="${STATE_DIR}/probe_fails"
ALERTED_FILE="${STATE_DIR}/alerted"
UNIT="postgresql.service"

send_alert() {
	local msg="$1"
	local tag="${2:-warning}"
	if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
		if ! "$NOTIFY_BIN" "$msg" "$tag"; then
			echo "WARN: [postgres-watchdog] Notification handler '$NOTIFY_BIN' failed." >&2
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
	echo "WARN: [postgres-watchdog] ${UNIT} is in failed state. Resetting and starting..." >&2
	send_alert_once "PostgreSQL: Unit ${UNIT} entered failed state. Resetting and starting." "rotating_light"
	systemctl reset-failed "$UNIT"
	systemctl start "$UNIT"
	exit 0
fi

if ! systemctl is-active --quiet "$UNIT"; then
	echo "INFO: [postgres-watchdog] ${UNIT} is not active; skipping probe."
	exit 0
fi

probe_ok=0
if runuser -u postgres -- pg_isready -h "$PG_SOCKET_DIR" -p "$PG_PORT" -U postgres -d postgres -t 5 -q; then
	probe=$(runuser -u postgres -- psql -h "$PG_SOCKET_DIR" -p "$PG_PORT" -At -c "SELECT 1;" 2>/dev/null || true)
	if [ "$probe" = "1" ]; then
		probe_ok=1
	fi
fi

if [ "$probe_ok" -eq 1 ]; then
	rm -f "$FAIL_FILE"
	if [ -f "$ALERTED_FILE" ]; then
		rm -f "$ALERTED_FILE"
		send_alert "PostgreSQL: Database recovered and accepting queries on port ${PG_PORT}." "white_check_mark"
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
	echo "WARN: [postgres-watchdog] Query probe failed ${fails} consecutive times. Restarting ${UNIT}..." >&2
	rm -f "$FAIL_FILE"
	send_alert_once "PostgreSQL: Query probe failed ${fails} times. Restarting ${UNIT}." "rotating_light"
	systemctl restart "$UNIT"
else
	echo "INFO: [postgres-watchdog] Query probe failed (attempt ${fails}/${FAILURE_THRESHOLD})."
fi
