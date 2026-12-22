#!/usr/bin/env bash
set -euo pipefail

: "${BARK_LOCAL_URL:=http://127.0.0.1:8087}"
: "${BARK_PUBLIC_URL:=${BARK_LOCAL_URL}}"
: "${BARK_KEYS_FILE:=}"
: "${BARK_BRIDGE:=0}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

check_health() {
	local rc=0
	if ! systemctl is-active --quiet bark-server.service; then
		echo "[FAIL] bark-server.service is not active" >&2
		return 1
	fi
	if ! curl -fsS -m 5 -o /dev/null "${BARK_LOCAL_URL}/healthz"; then
		echo "[FAIL] bark-server health endpoint unreachable at ${BARK_LOCAL_URL}/healthz" >&2
		return 1
	fi
	echo "[PASS] bark-server is active and healthy (${BARK_PUBLIC_URL})"

	if [ "$BARK_BRIDGE" = 1 ]; then
		if systemctl is-active --quiet bark-bridge.service; then
			echo "[PASS] bark-bridge is forwarding ntfy messages"
		else
			echo "[FAIL] bark-bridge.service is not active" >&2
			rc=1
		fi
	else
		echo "[INFO] bark-bridge disabled: no device keys configured (sops secret 'bark_device_keys')"
	fi
	return "$rc"
}

device_keys() {
	if [ -z "$BARK_KEYS_FILE" ]; then
		echo "Error: no device keys configured (sops secret 'bark_device_keys')." >&2
		return 1
	fi
	if [ ! -r "$BARK_KEYS_FILE" ]; then
		echo "Error: cannot read ${BARK_KEYS_FILE}; try running with sudo." >&2
		return 1
	fi
	sed -e 's/#.*//' -e 's/,/\n/g' "$BARK_KEYS_FILE" | tr -d ' \t\r' | grep -v '^$'
}

send_test() {
	local body="${1:-Test notification from $(uname -n)}"
	local keys
	keys="$(device_keys)"
	jq -n --arg body "$body" --arg keys "$keys" \
		'{title: "🔔 Bark Test", body: $body, group: "test", level: "timeSensitive",
		  device_keys: ($keys | split("\n"))}' |
		curl -fsS -m 15 -H 'Content-Type: application/json; charset=utf-8' -d @- "${BARK_LOCAL_URL}/push" |
		jq -r '.data[] | "\(.device_key[0:4])…  \(if .code == 200 then "delivered to APNs" else "FAILED (\(.code)): \(.message)" end)"'
}

case "$cmd" in
check)
	check_health
	;;
status)
	echo "=== Bark Status ==="
	systemctl status bark-server.service bark-bridge.service --lines=5 --no-pager || true
	echo ""
	check_health || true
	echo "Server URL for the Bark app: ${BARK_PUBLIC_URL}"
	;;
test)
	send_test "$@"
	;;
logs)
	exec journalctl -u bark-server.service -u bark-bridge.service -n "${1:-50}" --no-pager
	;;
help | --help | -h)
	cat <<'USAGE'
Usage: bark-ctl <command> [args]

Commands:
  check             Verify bark-server (unit, /healthz) and the ntfy bridge
  status            Show unit status and the server URL for the Bark app
  test [<message>]  Push a test notification straight to all device keys (root)
  logs [<lines>]    Show recent bark-server and bark-bridge journal logs
USAGE
	;;
*)
	echo "Unknown command: $cmd" >&2
	echo "Run 'bark-ctl help' for usage." >&2
	exit 1
	;;
esac
