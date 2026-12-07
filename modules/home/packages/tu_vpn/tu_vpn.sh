#!/usr/bin/env bash
set -euo pipefail

# Thin front end for tu-vpn.service (modules/system/openconnect.nix), which runs
# openconnect as root with fixed arguments and root-only credentials.
UNIT="tu-vpn.service"
INTERFACE="tu-vpn"
CONNECT_TIMEOUT=30

show_help() {
	cat <<EOF
Usage: tu-vpn [COMMAND]

Manage the TU Wien VPN connection.

Commands:
  up, start       Connect to TU Wien VPN
  down, stop      Disconnect from TU Wien VPN
  status          Show whether the VPN is connected
  logs            Follow the VPN log
  -h, --help      Display this help message

Credentials come from SOPS (secrets/common/tu-vpn.yaml):
tu_vpn_user, tu_vpn_pass and tu_vpn_totp.
EOF
}

notify() {
	if command -v notify-send &>/dev/null; then
		notify-send "TU Wien VPN" "$1" --icon="$2" || true
	fi
}

is_connected() {
	ip link show "$INTERFACE" &>/dev/null
}

case "${1:-}" in
"" | -h | --help | help)
	show_help
	;;
status)
	if is_connected; then
		echo "🟢 TU Wien VPN is connected (interface: $INTERFACE)"
	elif systemctl is-active --quiet "$UNIT"; then
		echo "🟡 TU Wien VPN is connecting"
	else
		echo "🔴 TU Wien VPN is disconnected"
	fi
	;;
logs)
	exec journalctl -u "$UNIT" -f
	;;
down | stop)
	if ! systemctl is-active --quiet "$UNIT"; then
		echo "VPN is not running."
		exit 0
	fi
	echo "Stopping TU Wien VPN..."
	systemctl stop "$UNIT"
	echo "VPN stopped."
	notify "Disconnected" network-vpn-disconnected
	;;
up | start)
	if systemctl is-active --quiet "$UNIT"; then
		echo "⚠️ VPN is already running. Run 'tu-vpn down' to disconnect."
		exit 0
	fi
	echo "Starting TU Wien VPN..."
	systemctl start "$UNIT"

	for ((i = 0; i < CONNECT_TIMEOUT; i++)); do
		if is_connected; then
			echo "✅ Connected."
			notify "Connected" network-vpn
			exit 0
		fi
		if ! systemctl is-active --quiet "$UNIT"; then
			break
		fi
		sleep 1
	done

	echo "❌ Failed to establish the connection. Last log lines:"
	journalctl -u "$UNIT" -n 15 --no-pager -o cat || true
	# Leave nothing half-connected behind after a timeout
	systemctl stop "$UNIT" 2>/dev/null || true
	notify "Connection failed" dialog-error
	exit 1
	;;
*)
	echo "Error: Unknown command '$1'"
	echo
	show_help
	exit 1
	;;
esac
