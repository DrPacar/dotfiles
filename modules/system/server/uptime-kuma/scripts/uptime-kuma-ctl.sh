#!/usr/bin/env bash
set -euo pipefail

: "${KUMA_PORT:=3001}"
: "${KUMA_LOCAL_URL:=http://127.0.0.1:${KUMA_PORT}}"
: "${KUMA_EXTERNAL_URL:=${KUMA_LOCAL_URL}}"
: "${KUMA_DB_PATH:=/var/lib/uptime-kuma/kuma.db}"
: "${KUMA_RETENTION_DAYS:=60}"

cmd="${1:-help}"
if [ "$#" -gt 0 ]; then
	shift
fi

require_root() {
	if [ "$(id -u)" -ne 0 ]; then
		echo "Error: 'uptime-kuma-ctl ${cmd}' requires root privileges (run with sudo)." >&2
		exit 1
	fi
}

resolve_db_path() {
	if [ -f "$KUMA_DB_PATH" ]; then
		echo "$KUMA_DB_PATH"
	elif [ -f "/var/lib/private/uptime-kuma/kuma.db" ]; then
		echo "/var/lib/private/uptime-kuma/kuma.db"
	else
		echo "$KUMA_DB_PATH"
	fi
}

check_health() {
	if ! systemctl is-active --quiet uptime-kuma.service; then
		echo "[FAIL] uptime-kuma.service is not active" >&2
		return 1
	fi

	local resp
	resp=$(curl -fsS -m 5 "${KUMA_LOCAL_URL}/api/entry-page" || true)
	if [ -z "$resp" ] || ! printf '%s' "$resp" | jq -e '.type' >/dev/null 2>&1; then
		echo "[FAIL] Uptime Kuma API probe failed at ${KUMA_LOCAL_URL}/api/entry-page" >&2
		return 1
	fi

	echo "[PASS] Uptime Kuma is healthy (${KUMA_EXTERNAL_URL})"
}

show_status() {
	echo "=== Uptime Kuma Service ==="
	systemctl status uptime-kuma.service uptime-kuma-sync.service --lines=2 --no-pager || true
	echo ""
	echo "Endpoint:  ${KUMA_EXTERNAL_URL} (local ${KUMA_LOCAL_URL})"
	echo "Retention: ${KUMA_RETENTION_DAYS} days"

	if [ "$(id -u)" -ne 0 ]; then
		echo "(Run with sudo for SQLite monitor & retention stats)"
		return 0
	fi

	local db
	db=$(resolve_db_path)
	if [ ! -f "$db" ]; then
		echo "Database missing at ${db}"
		return 0
	fi

	echo ""
	echo "=== SQLite & Monitor Summary ==="
	python3 - "$db" <<'PY'
import os, sqlite3, sys
db = sys.argv[1]
con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
size_mb = os.path.getsize(db) / (1024 * 1024)
wal = db + "-wal"
wal_mb = os.path.getsize(wal) / (1024 * 1024) if os.path.exists(wal) else 0.0
total_m = con.execute("SELECT count(*) FROM monitor").fetchone()[0]
active_m = con.execute("SELECT count(*) FROM monitor WHERE active = 1").fetchone()[0]
hb_count = con.execute("SELECT count(*) FROM heartbeat").fetchone()[0]
settings = dict(con.execute("SELECT key, value FROM setting WHERE key IN ('keepDataPeriodDays', 'trustProxy', 'checkUpdate', 'primaryBaseURL')").fetchall())
latest_down = con.execute("""
    SELECT m.name, h.status
    FROM monitor m
    JOIN heartbeat h ON h.id = (SELECT id FROM heartbeat WHERE monitor_id = m.id ORDER BY time DESC LIMIT 1)
    WHERE m.active = 1 AND h.status != 1
    ORDER BY m.name
""").fetchall()
print(f"DB Size:   {size_mb:.2f} MiB (WAL {wal_mb:.2f} MiB, {hb_count} heartbeat rows)")
print(f"Monitors:  {active_m}/{total_m} active | Non-UP right now: {len(latest_down)}")
print(f"Settings:  retention={settings.get('keepDataPeriodDays', '?')}d, trustProxy={settings.get('trustProxy', '?')}, checkUpdate={settings.get('checkUpdate', '?')}, baseURL={settings.get('primaryBaseURL', '?')}")
if latest_down:
    print("Alerts:    " + ", ".join(f"{name} (status={st})" for name, st in latest_down))
PY
}

list_monitors() {
	require_root
	local db
	db=$(resolve_db_path)
	python3 - "$db" <<'PY'
import sqlite3, sys
db = sys.argv[1]
con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
rows = con.execute("""
    SELECT m.id, m.name, m.type, m.interval, m.active,
           COALESCE((SELECT h.status FROM heartbeat h WHERE h.monitor_id = m.id ORDER BY h.time DESC LIMIT 1), -1),
           COALESCE((SELECT h.ping FROM heartbeat h WHERE h.monitor_id = m.id ORDER BY h.time DESC LIMIT 1), -1)
    FROM monitor m
    ORDER BY m.id
""").fetchall()
status_map = {1: "UP", 0: "DOWN", 2: "PENDING", 3: "MAINT", -1: "NONE"}
print(f"{'ID':>3}  {'NAME':<24} {'TYPE':<6} {'INT':>4}s  {'STATE':<8} {'PING':>7}")
for mid, name, mtype, interval, active, st, ping in rows:
    s = status_map.get(st, str(st)) if active else "PAUSED"
    p = f"{ping}ms" if isinstance(ping, (int, float)) and ping >= 0 else "-"
    print(f"{mid:>3}  {name:<24} {mtype:<6} {interval:>4}s  {s:<8} {p:>7}")
PY
}

case "$cmd" in
check)
	check_health
	;;
status)
	show_status
	;;
monitors)
	list_monitors
	;;
sync)
	require_root
	systemctl restart uptime-kuma-sync.service
	journalctl -u uptime-kuma-sync.service -n 20 --no-pager
	;;
logs)
	journalctl -n "${1:-60}" --no-pager _SYSTEMD_UNIT=uptime-kuma.service + UNIT=uptime-kuma.service + _SYSTEMD_UNIT=uptime-kuma-sync.service + SERVER_SERVICE=uptime-kuma
	;;
help | -h | --help)
	cat <<'EOF'
Usage: uptime-kuma-ctl <command> [args]

Commands:
  status        Show service state, HTTP probe status, DB size, and settings
  check         Verify active systemd unit and HTTP /api/entry-page response
  monitors      List all configured monitors with latest heartbeat state and latency (sudo)
  sync          Re-run declarative uptime-kuma-sync.service and display output (sudo)
  logs [n]      Show last [n] journal lines (default 60) for uptime-kuma, sync, and its supervisor
EOF
	;;
*)
	echo "Unknown command: ${cmd}" >&2
	echo "Run 'uptime-kuma-ctl help' for usage." >&2
	exit 1
	;;
esac
