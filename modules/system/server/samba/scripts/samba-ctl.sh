#!/usr/bin/env bash
set -euo pipefail

: "${SMB_PORT:=445}"
: "${SMB_WSDD_ENABLED:=1}"
: "${SMB_NMBD_ENABLED:=0}"
: "${SMB_MIN_PROTOCOL:=SMB2_10}"
: "${SMB_MAX_PROTOCOL:=SMB3_11}"
: "${SMB_INTERFACES:=all}"
: "${SMB_SHARE_PATHS:=}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

units=("samba-smbd.service")
if [ "$SMB_WSDD_ENABLED" = "1" ]; then
	units+=("samba-wsdd.service")
fi
if [ "$SMB_NMBD_ENABLED" = "1" ]; then
	units+=("samba-nmbd.service")
fi

require_root() {
	if [ "$(id -u)" -ne 0 ]; then
		echo "Error: 'samba-ctl ${cmd}' requires root privileges (run with sudo)." >&2
		exit 1
	fi
}

check_health() {
	local u
	for u in "${units[@]}"; do
		if ! systemctl is-active --quiet "$u"; then
			echo "[FAIL] ${u} is not active" >&2
			return 1
		fi
	done

	if ! ss -H -ltn "sport = :${SMB_PORT}" | grep -q .; then
		echo "[FAIL] Samba is not listening on TCP port ${SMB_PORT}" >&2
		return 1
	fi

	if ! testparm -s >/dev/null 2>&1; then
		echo "[FAIL] testparm configuration validation failed" >&2
		return 1
	fi

	if [ "$(id -u)" -eq 0 ]; then
		if ! smbstatus -p >/dev/null 2>&1; then
			echo "[FAIL] smbstatus failed to inspect active smbd state" >&2
			return 1
		fi
	fi

	echo "[PASS] Samba stack is healthy (port=${SMB_PORT}, min=${SMB_MIN_PROTOCOL}, max=${SMB_MAX_PROTOCOL}, interfaces=${SMB_INTERFACES})"
}

show_status() {
	echo "=== Samba Services ==="
	systemctl status "${units[@]}" --lines=2 --no-pager || true
	echo ""

	echo "=== Listening Sockets ==="
	ss -tulpn | grep -E ":(445|139|137|138|5357)\b" || true
	echo ""

	echo "=== Config Summary ==="
	echo "Protocol:   ${SMB_MIN_PROTOCOL} .. ${SMB_MAX_PROTOCOL}"
	echo "Interfaces: ${SMB_INTERFACES}"
	if [ -n "$SMB_SHARE_PATHS" ]; then
		local IFS=':' p
		for p in $SMB_SHARE_PATHS; do
			if [ -d "$p" ]; then
				df -h "$p" | awk -v path="$p" 'NR==2 {printf "Share Path: %s (size=%s, used=%s, avail=%s, use=%s)\n", path, $2, $3, $4, $5}'
			else
				echo "Share Path: ${p} (missing!)"
			fi
		done
	fi
}

show_sessions() {
	require_root
	echo "=== Active Samba Sessions & Locks ==="
	smbstatus
}

case "$cmd" in
check)
	check_health
	;;
status)
	show_status
	;;
sessions)
	show_sessions
	;;
testparm)
	testparm -s
	;;
logs)
	journalctl -n "${1:-60}" --no-pager _SYSTEMD_UNIT=samba-smbd.service + UNIT=samba-smbd.service + _SYSTEMD_UNIT=samba-wsdd.service + _SYSTEMD_UNIT=samba-nmbd.service + SERVER_SERVICE=samba
	;;
help | -h | --help)
	cat <<'EOF'
Usage: samba-ctl <command> [args]

Commands:
  status        Show Samba units, listening sockets, protocol/interfaces, and share disk usage
  check         Verify active Samba units, TCP port 445 listener, and smb.conf validity
  sessions      Show active SMB client sessions, open shares, and file locks (sudo)
  testparm      Dump parsed active Samba configuration (testparm -s)
  logs [n]      Show last [n] journal lines (default 60) for Samba services and their supervisor
EOF
	;;
*)
	echo "Unknown command: ${cmd}" >&2
	echo "Run 'samba-ctl help' for usage." >&2
	exit 1
	;;
esac
