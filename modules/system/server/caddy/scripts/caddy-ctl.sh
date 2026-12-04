#!/usr/bin/env bash
set -euo pipefail

: "${CADDY_ADMIN_URL:=http://127.0.0.1:2019}"
: "${CADDY_LOCAL_URL:=http://127.0.0.1}"
: "${CADDY_EXTERNAL_URL:=http://127.0.0.1}"
: "${CADDY_CERT_DOMAINS:=}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

require_root() {
	if [ "$(id -u)" -ne 0 ]; then
		echo "Error: 'caddy-ctl ${cmd}' requires root privileges (run with sudo)." >&2
		exit 1
	fi
}

check_health() {
	if ! systemctl is-active --quiet caddy.service; then
		echo "[FAIL] caddy.service is not active" >&2
		return 1
	fi

	if ! curl -fsS -m 5 "${CADDY_ADMIN_URL}/config/" >/dev/null 2>&1; then
		echo "[FAIL] Caddy Admin API unreachable at ${CADDY_ADMIN_URL}" >&2
		return 1
	fi

	local dash_code
	dash_code=$(curl -sS -o /dev/null -w "%{http_code}" -m 5 "${CADDY_LOCAL_URL}/" || true)
	if [ "$dash_code" != "200" ]; then
		echo "[FAIL] Caddy dashboard endpoint returned HTTP ${dash_code:-error} at ${CADDY_LOCAL_URL}/" >&2
		return 1
	fi

	if [ "$(id -u)" -eq 0 ]; then
		if [ -f /etc/caddy/caddy_config ]; then
			if ! caddy validate --config /etc/caddy/caddy_config --adapter caddyfile >/dev/null 2>&1; then
				echo "[FAIL] Caddyfile validation failed for /etc/caddy/caddy_config" >&2
				return 1
			fi
		fi

		if [ -n "$CADDY_CERT_DOMAINS" ]; then
			local IFS=':' d cert_file end_epoch now_epoch days_left
			now_epoch=$(date +%s)
			for d in $CADDY_CERT_DOMAINS; do
				cert_file="/var/lib/acme/${d}/cert.pem"
				if [ ! -r "$cert_file" ]; then
					echo "[FAIL] ACME certificate missing: ${cert_file}" >&2
					return 1
				fi
				end_epoch=$(date -d "$(openssl x509 -in "$cert_file" -noout -enddate | cut -d= -f2)" +%s 2>/dev/null || echo 0)
				days_left=$(((end_epoch - now_epoch) / 86400))
				if [ "$days_left" -lt 7 ]; then
					echo "[FAIL] ACME certificate for ${d} expires in ${days_left} days" >&2
					return 1
				fi
			done
		fi
	fi

	echo "[PASS] Caddy reverse proxy is healthy (${CADDY_EXTERNAL_URL})"
}

show_status() {
	echo "=== Caddy Service ==="
	systemctl status caddy.service --lines=3 --no-pager || true
	echo ""
	echo "Endpoint:  ${CADDY_EXTERNAL_URL} (local ${CADDY_LOCAL_URL})"
	echo "Admin API: ${CADDY_ADMIN_URL}"
	if [ -f /etc/caddy/caddy_config ]; then
		local vhost_count
		vhost_count=$(grep -cE '^(https?://[^ ]+)' /etc/caddy/caddy_config || true)
		echo "VHosts:    ${vhost_count} declared blocks in /etc/caddy/caddy_config"
	fi
	if [ "$(id -u)" -eq 0 ] && [ -d /var/log/caddy ]; then
		echo "Logs Dir:  /var/log/caddy ($(du -sh /var/log/caddy 2>/dev/null | cut -f1))"
	fi
}

show_certs() {
	require_root
	echo "=== ACME Certificates ==="
	local now_epoch found=0 cert_file domain end_date end_epoch days_left issuer
	now_epoch=$(date +%s)
	shopt -s nullglob
	for cert_file in /var/lib/acme/*/cert.pem; do
		found=1
		domain=$(basename "$(dirname "$cert_file")")
		end_date=$(openssl x509 -in "$cert_file" -noout -enddate | cut -d= -f2)
		end_epoch=$(date -d "$end_date" +%s 2>/dev/null || echo 0)
		days_left=$(((end_epoch - now_epoch) / 86400))
		issuer=$(openssl x509 -in "$cert_file" -noout -issuer | sed 's/^issuer=//')
		printf "%-22s %3dd left   expires=%s  (%s)\n" "$domain" "$days_left" "$end_date" "$issuer"
	done
	shopt -u nullglob
	if [ "$found" -eq 0 ]; then
		echo "No ACME certificates found under /var/lib/acme."
	fi
}

case "$cmd" in
check)
	check_health
	;;
status)
	show_status
	;;
certs)
	show_certs
	;;
vhosts)
	grep -E '^(https?://|	reverse_proxy )' /etc/caddy/caddy_config || true
	;;
logs)
	journalctl -n "${1:-60}" --no-pager _SYSTEMD_UNIT=caddy.service + UNIT=caddy.service + SERVER_SERVICE=caddy
	;;
help | -h | --help)
	cat <<'EOF'
Usage: caddy-ctl <command> [args]

Commands:
  status        Show Caddy systemd status, endpoint info, vhost count, and log directory size
  check         Verify Caddy service, Admin API, dashboard HTTP response, Caddyfile, and ACME expiry
  certs         Show ACME wildcard certificate expiration dates and issuers (sudo)
  vhosts        List configured virtual host blocks and upstream reverse proxies
  logs [n]      Show last [n] journal lines (default 60) for caddy and its supervisor
EOF
	;;
*)
	echo "Unknown command: ${cmd}" >&2
	echo "Run 'caddy-ctl help' for usage." >&2
	exit 1
	;;
esac
