#!/usr/bin/env bash
set -euo pipefail

: "${PAPERLESS_PORT:=28981}"
: "${PAPERLESS_LOCAL_URL:=http://127.0.0.1:${PAPERLESS_PORT}}"
: "${PAPERLESS_EXTERNAL_URL:=${PAPERLESS_LOCAL_URL}}"
: "${PAPERLESS_DATA_DIR:=/var/lib/paperless}"
: "${PAPERLESS_MEDIA_DIR:=/var/lib/paperless/media}"
: "${PAPERLESS_CONSUME_DIR:=/var/lib/paperless/consume}"
: "${PAPERLESS_EXPORT_DIR:=/var/lib/paperless/export}"
: "${PAPERLESS_EXPORTER_ENABLED:=1}"
: "${PAPERLESS_USE_POSTGRES:=0}"
: "${PAPERLESS_OFFICE_ENABLED:=1}"
: "${PAPERLESS_TIKA_URL:=http://127.0.0.1:9998}"
: "${PAPERLESS_GOTENBERG_URL:=http://127.0.0.1:28982}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

core_units=(
	"redis-paperless.service"
	"paperless-scheduler.service"
	"paperless-task-queue.service"
	"paperless-consumer.service"
	"paperless-web.service"
)

check_health() {
	local u
	for u in "${core_units[@]}"; do
		if ! systemctl is-active --quiet "$u"; then
			echo "[FAIL] ${u} is not active" >&2
			return 1
		fi
	done

	if [ "$(id -u)" -eq 0 ] || [ -x /run/redis-paperless ]; then
		if [ ! -S /run/redis-paperless/redis.sock ]; then
			echo "[FAIL] Redis socket /run/redis-paperless/redis.sock missing" >&2
			return 1
		fi
	fi

	if [ "$PAPERLESS_USE_POSTGRES" = "1" ]; then
		if ! systemctl is-active --quiet postgresql.service; then
			echo "[FAIL] postgresql.service is not active" >&2
			return 1
		fi
	fi

	if [ "$PAPERLESS_OFFICE_ENABLED" = "1" ]; then
		if ! systemctl is-active --quiet tika.service; then
			echo "[FAIL] tika.service is not active" >&2
			return 1
		fi
		if ! systemctl is-active --quiet gotenberg.service; then
			echo "[FAIL] gotenberg.service is not active" >&2
			return 1
		fi
		if ! curl -fsS -m 5 "${PAPERLESS_GOTENBERG_URL}/health" >/dev/null 2>&1; then
			echo "[FAIL] Gotenberg health check failed at ${PAPERLESS_GOTENBERG_URL}/health" >&2
			return 1
		fi
		if ! curl -fsS -m 5 "${PAPERLESS_TIKA_URL}/tika" >/dev/null 2>&1; then
			echo "[FAIL] Tika check failed at ${PAPERLESS_TIKA_URL}/tika" >&2
			return 1
		fi
	fi

	local http_code
	http_code=$(curl -sS -m 5 -o /dev/null -w "%{http_code}" "${PAPERLESS_LOCAL_URL}/" || echo "000")
	if [ "$http_code" != "200" ] && [ "$http_code" != "302" ]; then
		echo "[FAIL] Paperless web endpoint ${PAPERLESS_LOCAL_URL}/ returned HTTP ${http_code}" >&2
		return 1
	fi

	for d in "$PAPERLESS_DATA_DIR" "$PAPERLESS_MEDIA_DIR" "$PAPERLESS_CONSUME_DIR"; do
		if [ ! -d "$d" ]; then
			echo "[FAIL] Missing directory: $d" >&2
			return 1
		fi
	done

	echo "[PASS] Paperless-ngx stack is healthy (${PAPERLESS_EXTERNAL_URL})"
}

show_stats() {
	if [ "$(id -u)" -ne 0 ]; then
		echo "(Run with sudo for document counts)"
		return 0
	fi
	if [ "$PAPERLESS_USE_POSTGRES" = "1" ]; then
		local stats
		stats=$(sudo -u postgres psql -At -d paperless -c "SELECT (SELECT count(*) FROM documents_document), (SELECT count(*) FROM documents_correspondent), (SELECT count(*) FROM documents_tag), (SELECT count(*) FROM auth_user WHERE username != 'AnonymousUser');" 2>/dev/null || true)
		if [ -n "$stats" ]; then
			IFS='|' read -r docs corrs tags users <<<"$stats"
			echo "Backend:   PostgreSQL (docs=${docs}, correspondents=${corrs}, tags=${tags}, users=${users})"
		fi
	elif [ -f "${PAPERLESS_DATA_DIR}/db.sqlite3" ]; then
		local stats
		stats=$(sqlite3 "${PAPERLESS_DATA_DIR}/db.sqlite3" "SELECT (SELECT count(*) FROM documents_document) || '|' || (SELECT count(*) FROM documents_correspondent) || '|' || (SELECT count(*) FROM documents_tag) || '|' || (SELECT count(*) FROM auth_user WHERE username != 'AnonymousUser');" 2>/dev/null || true)
		if [ -n "$stats" ]; then
			IFS='|' read -r docs corrs tags users <<<"$stats"
			echo "Backend:   SQLite (docs=${docs}, correspondents=${corrs}, tags=${tags}, users=${users})"
		fi
	fi
}

case "$cmd" in
check)
	check_health
	;;
status)
	echo "=== Paperless Services ==="
	systemctl status "${core_units[@]}" --lines=2 --no-pager || true
	if [ "$PAPERLESS_OFFICE_ENABLED" = "1" ]; then
		echo ""
		echo "=== Office Parsers ==="
		systemctl status tika.service gotenberg.service --lines=2 --no-pager || true
	fi
	echo ""
	check_health || true
	show_stats
	if [ "$PAPERLESS_EXPORTER_ENABLED" = "1" ] && [ -d "$PAPERLESS_EXPORT_DIR" ]; then
		echo "Export:    ${PAPERLESS_EXPORT_DIR} ($(du -sh "$PAPERLESS_EXPORT_DIR" 2>/dev/null | cut -f1))"
	fi
	;;
logs)
	unit="${1:-paperless-task-queue}"
	unit="${unit%.service}"
	exec journalctl -u "${unit}.service" -f
	;;
export)
	if [ "$PAPERLESS_EXPORTER_ENABLED" != "1" ]; then
		echo "Error: paperless.exporter is disabled." >&2
		exit 1
	fi
	if [ "$(id -u)" -ne 0 ]; then
		exec sudo systemctl start paperless-exporter.service
	fi
	exec systemctl start paperless-exporter.service
	;;
manage)
	if ! command -v paperless-manage >/dev/null 2>&1; then
		echo "Error: paperless-manage not found in PATH." >&2
		exit 1
	fi
	if [ "$(id -u)" -ne 0 ]; then
		exec sudo paperless-manage "$@"
	fi
	exec paperless-manage "$@"
	;;
help | --help | -h)
	echo "Paperless-ngx Management CLI"
	echo ""
	echo "Usage: paperless-ctl <command>"
	echo ""
	echo "Commands:"
	echo "  status         Show Paperless services, office parsers, DB stats, and health"
	echo "  check          Run non-interactive health check (services, Redis, DB, Tika/Gotenberg, HTTP)"
	echo "  export         Trigger an immediate portable export via paperless-exporter.service"
	echo "  manage <args>  Run paperless-manage subcommands (e.g. document_sanity_checker)"
	echo "  logs [unit]    Follow journal logs (default: paperless-task-queue)"
	;;
*)
	echo "Unknown command: $cmd" >&2
	echo "Run 'paperless-ctl --help' for usage." >&2
	exit 1
	;;
esac
