#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# System VPN: Connectivity Watchdog, Auto-Healing & Alerting
# =============================================================================
#
# Purpose:
#   Periodic end-to-end check of the WireGuard tunnel.
#   - Start loop: the unit restarts itself forever (Restart=on-failure without a
#     start limit), so it never reaches "failed". A unit waiting to restart, or
#     one whose restart counter grew while it is not active, is reported once.
#   - Failed unit (e.g. after a manual reset): revived and reported.
#   - Deliberately stopped unit: left alone.
#   - Freshly (re)started tunnel: not probed for GRACE_SEC, because it has no
#     handshake yet and would otherwise be restarted again in a loop.
#   - Dead peer (handshake older than MAX_AGE) or 3 failed pings in a row
#     despite a fresh handshake: the tunnel is restarted.
#   Alerts are sent once per outage, plus one notification on recovery.
#
# Execution Context:
#   Triggered periodically by systemd timer `${IFACE}-watchdog.timer`.
# =============================================================================

: "${IFACE:?IFACE environment variable is required}"
PING_TARGET="${PING_TARGET:-1.1.1.1}"
MAX_AGE="${MAX_AGE:-180}"
GRACE_SEC="${GRACE_SEC:-90}"
NOTIFY_BIN="${NOTIFY_BIN:-}"

UNIT="wg-quick-${IFACE}.service"
STATE_DIR="/run/system-vpn"
FAIL_FILE="${STATE_DIR}/ping_fails_${IFACE}"
ALERTED_FILE="${STATE_DIR}/alerted_${IFACE}"
RESTARTS_FILE="${STATE_DIR}/restarts_${IFACE}"

log() {
	echo "$1: [system-vpn-watchdog] $2" >&2
}

send_alert() {
	local msg="$1"
	local tag="${2:-warning}"
	if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
		if ! "$NOTIFY_BIN" "$msg" "$tag"; then
			log WARN "Notification handler '$NOTIFY_BIN' failed."
		fi
	fi
}

send_alert_once() {
	if [ ! -f "$ALERTED_FILE" ]; then
		touch "$ALERTED_FILE"
		send_alert "$1" "${2:-warning}"
	fi
}

read_number() {
	local value
	value=$(cat "$1" 2>/dev/null || true)
	if [[ $value =~ ^[0-9]+$ ]]; then
		echo "$value"
	else
		echo 0
	fi
}

mkdir -p "$STATE_DIR"

ACTIVE_STATE=$(systemctl show --property ActiveState --value "$UNIT")
SUB_STATE=$(systemctl show --property SubState --value "$UNIT")
N_RESTARTS=$(systemctl show --property NRestarts --value "$UNIT")
[[ $N_RESTARTS =~ ^[0-9]+$ ]] || N_RESTARTS=0
LAST_RESTARTS=$(read_number "$RESTARTS_FILE")
echo "$N_RESTARTS" >"$RESTARTS_FILE"

# -----------------------------------------------------------------------------
# 1. Unit state: failed, restarting in a loop, or deliberately stopped
# -----------------------------------------------------------------------------
if [ "$ACTIVE_STATE" = "failed" ]; then
	log WARN "$UNIT is in failed state. Resetting and starting..."
	send_alert_once "System VPN (${IFACE}): ${UNIT} failed. Resetting and starting it; the host has no internet until it is up." "rotating_light"
	systemctl reset-failed "$UNIT"
	systemctl start --no-block "$UNIT"
	exit 0
fi

if [ "$ACTIVE_STATE" != "active" ]; then
	if [[ $SUB_STATE == auto-restart* ]] || [ "$N_RESTARTS" -gt "$LAST_RESTARTS" ]; then
		log WARN "$UNIT keeps failing to start (state ${ACTIVE_STATE}/${SUB_STATE}, ${N_RESTARTS} restarts). systemd keeps retrying."
		send_alert_once "System VPN (${IFACE}): ${UNIT} keeps failing to start (${N_RESTARTS} restarts); the host has no internet. See journalctl -u ${UNIT}." "rotating_light"
		exit 0
	fi
	if [ "$ACTIVE_STATE" = "activating" ] || [ "$ACTIVE_STATE" = "reloading" ]; then
		log INFO "$UNIT is starting; checking again next cycle."
		exit 0
	fi
	# Stopped on purpose (system-vpn stop): nothing to heal
	rm -f "$FAIL_FILE"
	exit 0
fi

# -----------------------------------------------------------------------------
# 2. Grace period after a (re)start
# -----------------------------------------------------------------------------
ACTIVE_SINCE=$(systemctl show --timestamp=unix --property ActiveEnterTimestamp --value "$UNIT")
ACTIVE_SINCE="${ACTIVE_SINCE#@}"
NOW=$(date +%s)
if [[ $ACTIVE_SINCE =~ ^[0-9]+$ ]] && [ $((NOW - ACTIVE_SINCE)) -lt "$GRACE_SEC" ]; then
	log INFO "$UNIT started $((NOW - ACTIVE_SINCE))s ago (grace ${GRACE_SEC}s); not probing yet."
	exit 0
fi

# -----------------------------------------------------------------------------
# 3. Probe connectivity strictly through the WireGuard interface
# -----------------------------------------------------------------------------
if ping -c 2 -W 3 -I "$IFACE" "$PING_TARGET" >/dev/null 2>&1; then
	rm -f "$FAIL_FILE"
	if [ -f "$ALERTED_FILE" ]; then
		rm -f "$ALERTED_FILE"
		send_alert "System VPN (${IFACE}): Tunnel connectivity restored." "white_check_mark"
	fi
	exit 0
fi

# -----------------------------------------------------------------------------
# 4. Ping failed: evaluate consecutive failures and handshake age
# -----------------------------------------------------------------------------
FAILS=$(($(read_number "$FAIL_FILE") + 1))
if ! echo "$FAILS" >"$FAIL_FILE"; then
	log WARN "Failed to persist failure count to $FAIL_FILE."
fi

LATEST_HANDSHAKE=$(wg show "$IFACE" latest-handshakes 2>/dev/null | awk '{print $2}' | sort -n | tail -n 1 || true)
if [[ $LATEST_HANDSHAKE =~ ^[0-9]+$ ]] && [ "$LATEST_HANDSHAKE" -gt 0 ]; then
	AGE=$((NOW - LATEST_HANDSHAKE))
	AGE_TEXT="${AGE}s ago"
else
	AGE=$((MAX_AGE + 1))
	AGE_TEXT="never"
fi

if [ "$AGE" -gt "$MAX_AGE" ]; then
	log WARN "Ping to $PING_TARGET failed on $IFACE and the last handshake was ${AGE_TEXT} (limit ${MAX_AGE}s). Restarting $UNIT..."
	rm -f "$FAIL_FILE"
	send_alert_once "System VPN (${IFACE}): Tunnel down (last handshake ${AGE_TEXT}). Restarting ${UNIT}." "rotating_light"
	systemctl restart --no-block "$UNIT"
elif [ "$FAILS" -ge 3 ]; then
	log WARN "Ping to $PING_TARGET failed 3 times in a row on $IFACE despite a handshake ${AGE_TEXT}. Restarting $UNIT..."
	rm -f "$FAIL_FILE"
	send_alert_once "System VPN (${IFACE}): 3 failed pings in a row despite a handshake ${AGE_TEXT}. Restarting ${UNIT}." "warning"
	systemctl restart --no-block "$UNIT"
else
	log INFO "Ping failed on $IFACE (attempt $FAILS/3, handshake ${AGE_TEXT}). Checking again next cycle."
fi
