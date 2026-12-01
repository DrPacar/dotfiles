#!/usr/bin/env bash
set -euo pipefail

: "${SMARTD_TEMP_WARN:=60}"
: "${SMARTD_TEMP_CRIT:=70}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

require_root() {
	if [ "$(id -u)" -ne 0 ]; then
		echo "Error: 'smartd-ctl ${cmd}' requires root privileges (run with sudo)." >&2
		exit 1
	fi
}

list_disks() {
	lsblk -dn -o NAME,TYPE | awk '$2 == "disk" && $1 !~ /^(zram|loop|ram)/ {print "/dev/" $1}'
}

check_health() {
	if ! systemctl is-active --quiet smartd.service; then
		echo "[FAIL] smartd.service is not active" >&2
		return 1
	fi

	if [ "$(id -u)" -ne 0 ]; then
		echo "[PASS] smartd daemon is active (run with sudo for SMART device self-test)"
		return 0
	fi

	local dev rc=0 checked=0
	for dev in $(list_disks); do
		checked=$((checked + 1))
		if ! smartctl -H "$dev" | grep -qE 'PASSED|OK'; then
			echo "[FAIL] SMART health failed on ${dev}" >&2
			rc=1
		fi
	done

	if [ "$checked" -eq 0 ]; then
		echo "[FAIL] No physical block devices found" >&2
		return 1
	fi

	if [ "$rc" -ne 0 ]; then
		return 1
	fi

	echo "[PASS] SMART health PASSED across ${checked} physical disk(s) (warn=${SMARTD_TEMP_WARN}C, crit=${SMARTD_TEMP_CRIT}C)"
}

show_status() {
	echo "=== smartd Service ==="
	systemctl status smartd.service --lines=3 --no-pager || true
	echo ""
	echo "Thresholds: warn=${SMARTD_TEMP_WARN}C, crit=${SMARTD_TEMP_CRIT}C"

	if [ "$(id -u)" -ne 0 ]; then
		echo "(Run with sudo for per-disk SMART summary)"
		return 0
	fi

	echo ""
	echo "=== Physical Disks ==="
	local dev health
	for dev in $(list_disks); do
		health=$(smartctl -H "$dev" 2>/dev/null | grep -E 'overall-health|SMART Health Status' | sed 's/.*: //' || echo "unknown")
		echo "${dev}: ${health}"
	done
}

show_health() {
	require_root
	local dev
	for dev in $(list_disks); do
		echo "=== ${dev} ==="
		smartctl -H -A "$dev" || true
		echo ""
	done
}

case "$cmd" in
check)
	check_health
	;;
status)
	show_status
	;;
health)
	show_health
	;;
logs)
	journalctl -u smartd.service -n "${1:-60}" --no-pager
	;;
help | -h | --help)
	cat <<'EOF'
Usage: smartd-ctl <command> [args]

Commands:
  status        Show smartd service status and disk health summary
  check         Verify smartd daemon and PASSED SMART overall health on all physical disks
  health        Display full SMART health & wear/temperature attributes (sudo)
  logs [n]      Show last [n] journal lines (default 60) for smartd.service
EOF
	;;
*)
	echo "Unknown command: ${cmd}" >&2
	echo "Run 'smartd-ctl help' for usage." >&2
	exit 1
	;;
esac
