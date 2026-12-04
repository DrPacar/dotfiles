#!/usr/bin/env bash
set -euo pipefail

: "${PG_PORT:=5432}"
: "${PG_SOCKET_DIR:=/run/postgresql}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

run_psql() {
	runuser -u postgres -- psql -h "$PG_SOCKET_DIR" -p "$PG_PORT" "$@"
}

require_root() {
	if [ "$(id -u)" -ne 0 ]; then
		echo "Error: 'postgres-ctl ${cmd}' requires root privileges (run with sudo)." >&2
		exit 1
	fi
}

check_health() {
	if ! systemctl is-active --quiet postgresql.service; then
		echo "[FAIL] postgresql.service is not active" >&2
		return 1
	fi

	if [ "$(id -u)" -eq 0 ]; then
		if ! runuser -u postgres -- pg_isready -h "$PG_SOCKET_DIR" -p "$PG_PORT" -U postgres -d postgres -t 5 -q; then
			echo "[FAIL] PostgreSQL not accepting connections at ${PG_SOCKET_DIR}:${PG_PORT}" >&2
			return 1
		fi

		local probe
		probe=$(run_psql -At -c "SELECT 1;" 2>/dev/null || true)
		if [ "$probe" != "1" ]; then
			echo "[FAIL] PostgreSQL SQL query probe failed" >&2
			return 1
		fi
	else
		if ! pg_isready -h 127.0.0.1 -p "$PG_PORT" -t 5 -q; then
			echo "[FAIL] PostgreSQL not accepting connections on 127.0.0.1:${PG_PORT}" >&2
			return 1
		fi
	fi

	echo "[PASS] PostgreSQL is healthy (port ${PG_PORT})"
}

show_status() {
	echo "=== PostgreSQL Service ==="
	systemctl status postgresql.service --lines=3 --no-pager || true
	echo ""

	if [ "$(id -u)" -ne 0 ]; then
		echo "(Run with sudo for live SQL configuration & database stats)"
		return 0
	fi

	echo "=== Tuned Parameters ==="
	run_psql -X -c "
		SELECT name, setting || COALESCE(' ' || unit, '') AS value
		FROM pg_settings
		WHERE name IN (
			'server_version',
			'shared_buffers',
			'effective_cache_size',
			'work_mem',
			'maintenance_work_mem',
			'wal_buffers',
			'min_wal_size',
			'max_wal_size',
			'checkpoint_completion_target',
			'wal_compression',
			'random_page_cost',
			'effective_io_concurrency',
			'max_connections',
			'max_worker_processes',
			'max_parallel_workers',
			'autovacuum_vacuum_scale_factor',
			'autovacuum_analyze_scale_factor',
			'log_min_duration_statement',
			'shared_preload_libraries'
		)
		ORDER BY name;
	"
}

show_stats() {
	require_root
	echo "=== Databases & Cache Hit Ratio ==="
	run_psql -X -c "
		SELECT
			d.datname AS database,
			pg_size_pretty(pg_database_size(d.datname)) AS size,
			s.numbackends AS conns,
			CASE
				WHEN (s.blks_hit + s.blks_read) = 0 THEN 'n/a'
				ELSE round(100.0 * s.blks_hit / (s.blks_hit + s.blks_read), 2)::text || '%'
			END AS cache_hit,
			s.xact_commit AS commits,
			s.xact_rollback AS rollbacks
		FROM pg_database d
		JOIN pg_stat_database s ON s.datid = d.oid
		WHERE NOT d.datistemplate
		ORDER BY pg_database_size(d.datname) DESC;
	"

	echo "=== Connections by State ==="
	run_psql -X -c "
		SELECT
			COALESCE(datname, '-') AS database,
			COALESCE(usename, '-') AS username,
			COALESCE(state, 'background') AS state,
			count(*) AS count
		FROM pg_stat_activity
		GROUP BY 1, 2, 3
		ORDER BY count DESC, database;
	"

	echo "=== Checkpointer / WAL Health ==="
	run_psql -X -c "
		SELECT
			checkpoints_timed,
			checkpoints_req,
			buffers_checkpoint,
			buffers_clean,
			buffers_backend,
			buffers_alloc
		FROM pg_stat_bgwriter;
	"
}

run_vacuum_analyze() {
	require_root
	local dbs db
	dbs=$(run_psql -At -c "SELECT datname FROM pg_database WHERE NOT datistemplate ORDER BY datname;")
	for db in $dbs; do
		echo "Running VACUUM (ANALYZE) on database '${db}'..."
		run_psql -d "$db" -c "VACUUM (ANALYZE);"
	done
	echo "Done."
}

case "$cmd" in
check)
	check_health
	;;
status)
	show_status
	;;
stats)
	show_stats
	;;
vacuum)
	run_vacuum_analyze
	;;
logs)
	journalctl -n "${1:-60}" --no-pager _SYSTEMD_UNIT=postgresql.service + UNIT=postgresql.service + SERVER_SERVICE=postgresql
	;;
help | -h | --help)
	cat <<'EOF'
Usage: postgres-ctl <command> [args]

Commands:
  status        Show systemd unit status and live tuned PostgreSQL parameters
  check         Verify PostgreSQL systemd state, socket readiness, and SQL query health
  stats         Show database sizes, buffer cache hit ratios, connections, and bgwriter stats (sudo)
  vacuum        Run VACUUM (ANALYZE) across all non-template databases (sudo)
  logs [n]      Show last [n] journal lines (default 60) for postgresql and its supervisor
EOF
	;;
*)
	echo "Unknown command: ${cmd}" >&2
	echo "Run 'postgres-ctl help' for usage." >&2
	exit 1
	;;
esac
