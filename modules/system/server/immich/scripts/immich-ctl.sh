#!/usr/bin/env bash
set -euo pipefail

: "${IMMICH_PORT:=2283}"
: "${IMMICH_ML_PORT:=3003}"
: "${IMMICH_LOCAL_URL:=http://127.0.0.1:${IMMICH_PORT}}"
: "${IMMICH_ML_URL:=http://127.0.0.1:${IMMICH_ML_PORT}}"
: "${IMMICH_EXTERNAL_URL:=${IMMICH_LOCAL_URL}}"
: "${IMMICH_MEDIA_DIR:=/var/lib/immich}"
: "${IMMICH_ML_ENABLED:=1}"
: "${IMMICH_HW_ACCEL_BACKEND:=vaapi}"
: "${IMMICH_STORAGE_TEMPLATE:=enabled}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

units=("redis-immich.service" "immich-server.service")
if [ "$IMMICH_ML_ENABLED" = "1" ]; then
	units+=("immich-machine-learning.service")
fi

check_health() {
	local u
	for u in "${units[@]}"; do
		if ! systemctl is-active --quiet "$u"; then
			echo "[FAIL] ${u} is not active" >&2
			return 1
		fi
	done

	if ! systemctl is-active --quiet postgresql.service; then
		echo "[FAIL] postgresql.service is not active" >&2
		return 1
	fi

	if [ "$(id -u)" -eq 0 ] || [ -x /run/redis-immich ]; then
		if [ ! -S /run/redis-immich/redis.sock ]; then
			echo "[FAIL] Redis socket /run/redis-immich/redis.sock missing" >&2
			return 1
		fi
	fi

	local ping_resp
	ping_resp=$(curl -fsS -m 5 "${IMMICH_LOCAL_URL}/api/server/ping" || true)
	if ! printf '%s' "$ping_resp" | grep -q '"pong"'; then
		echo "[FAIL] Immich server ping failed at ${IMMICH_LOCAL_URL}/api/server/ping" >&2
		return 1
	fi

	if [ "$IMMICH_ML_ENABLED" = "1" ]; then
		local ml_resp
		ml_resp=$(curl -fsS -m 5 "${IMMICH_ML_URL}/ping" || true)
		if [ "$ml_resp" != "pong" ]; then
			echo "[FAIL] Immich ML ping failed at ${IMMICH_ML_URL}/ping" >&2
			return 1
		fi
	fi

	if [ "$(id -u)" -eq 0 ] || [ -r "$IMMICH_MEDIA_DIR" ]; then
		if [ ! -d "$IMMICH_MEDIA_DIR" ]; then
			echo "[FAIL] Media directory missing: ${IMMICH_MEDIA_DIR}" >&2
			return 1
		fi
	fi

	echo "[PASS] Immich stack is healthy (${IMMICH_EXTERNAL_URL})"
}

show_stats() {
	if [ "$(id -u)" -ne 0 ]; then
		echo "(Run with sudo for DB & media stats)"
		return 0
	fi
	local stats
	stats=$(sudo -u postgres psql -At -d immich -c "SELECT (SELECT count(*) FROM asset WHERE \"deletedAt\" IS NULL), (SELECT count(*) FROM \"user\" WHERE \"deletedAt\" IS NULL), (SELECT count(*) FROM album WHERE \"deletedAt\" IS NULL), (SELECT count(*) FROM person WHERE \"isHidden\" = false);" 2>/dev/null || true)
	if [ -n "$stats" ]; then
		IFS='|' read -r assets users albums people <<<"$stats"
		echo "Database:  PostgreSQL + VectorChord (assets=${assets}, users=${users}, albums=${albums}, people=${people})"
	fi
	echo "Features:  hwAccel=${IMMICH_HW_ACCEL_BACKEND}, storageTemplate=${IMMICH_STORAGE_TEMPLATE}, ml=${IMMICH_ML_ENABLED}"
	if [ -d "$IMMICH_MEDIA_DIR" ]; then
		echo "Media Dir: ${IMMICH_MEDIA_DIR} ($(du -sh "$IMMICH_MEDIA_DIR" 2>/dev/null | cut -f1))"
	fi
	if [ -d "${IMMICH_MEDIA_DIR}/backups" ]; then
		local dump_count
		dump_count=$(find "${IMMICH_MEDIA_DIR}/backups" -maxdepth 1 -type f | wc -l)
		echo "DB Dumps:  ${IMMICH_MEDIA_DIR}/backups (${dump_count} files, $(du -sh "${IMMICH_MEDIA_DIR}/backups" 2>/dev/null | cut -f1))"
	fi
}

case "$cmd" in
check)
	check_health
	;;
status)
	echo "=== Immich Services ==="
	systemctl status "${units[@]}" --lines=2 --no-pager || true
	echo ""
	check_health || true
	show_stats
	;;
config)
	if [ "$(id -u)" -ne 0 ]; then
		exec sudo jq . /run/immich/config.json
	fi
	exec jq . /run/immich/config.json
	;;
logs)
	target="${1:-server}"
	case "$target" in
	server | immich-server) unit="immich-server.service" ;;
	ml | immich-machine-learning | machine-learning) unit="immich-machine-learning.service" ;;
	redis | redis-immich) unit="redis-immich.service" ;;
	*) unit="${target%.service}.service" ;;
	esac
	exec journalctl -u "$unit" -f
	;;
help | --help | -h)
	echo "Immich Management CLI"
	echo ""
	echo "Usage: immich-ctl <command>"
	echo ""
	echo "Commands:"
	echo "  status         Show Immich services, DB metrics, storage usage, and health"
	echo "  check          Run non-interactive health check (units, Redis, PostgreSQL, Server + ML ping)"
	echo "  config         Print active runtime /run/immich/config.json"
	echo "  logs [target]  Follow logs (server, ml, redis; default: server)"
	;;
*)
	echo "Unknown command: $cmd" >&2
	echo "Run 'immich-ctl --help' for usage." >&2
	exit 1
	;;
esac
