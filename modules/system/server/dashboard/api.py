#!/usr/bin/env python3
"""
dashboard-api.py

Lightweight HTTP daemon providing real-time host telemetry (CPU, RAM, disk,
temperature, uptime, network throughput) and per-service health + latency checks
for the server dashboard landing page. Zero external dependencies.
"""

from __future__ import annotations

import argparse
import glob
import http.server
import json
import logging
import os
import socket
import sys
import threading
import time

LOG_FORMAT = "[dashboard-api] %(levelname)-5s: %(message)s"
logging.basicConfig(level=logging.INFO, format=LOG_FORMAT)
logger = logging.getLogger("dashboard-api")


def format_speed(bytes_per_sec: float) -> str:
    """Format bytes per second into a compact human-readable transfer rate."""
    if bytes_per_sec < 0:
        bytes_per_sec = 0.0
    units = ["B/s", "KB/s", "MB/s", "GB/s"]
    val = float(bytes_per_sec)
    unit_idx = 0
    while val >= 1000.0 and unit_idx < len(units) - 1:
        val /= 1000.0
        unit_idx += 1
    if unit_idx == 0:
        return f"{int(val)} B/s"
    return f"{val:.1f} {units[unit_idx]}"


class MetricsCollector:
    """Collects host hardware telemetry, network throughput, and service reachability."""

    def __init__(self, services_map: dict[str, int], storage_paths: list[str], infra_specs: list[dict]):
        self.services_map = services_map
        self.storage_paths = storage_paths or ["/"]
        self.infra_specs = infra_specs or []
        self.lock = threading.Lock()

        self.rx_rate = 0.0
        self.tx_rate = 0.0
        self.cpu_pct = 0.0
        self.last_rx, self.last_tx = self._read_net_bytes()
        self.last_cpu_total, self.last_cpu_idle = self._read_cpu_times()
        self.last_time = time.monotonic()

        self.service_statuses, self.service_latencies = self._check_services()
        self.infra_statuses = self._check_infra()
        self.system_stats = self._read_system_stats()
        self.storage_stats = self._read_storage_stats()

        self.running = True
        self.worker_thread = threading.Thread(target=self._sampling_loop, daemon=True)
        self.worker_thread.start()

    def _read_net_bytes(self) -> tuple[int, int]:
        """Read received and transmitted bytes across non-virtual interfaces."""
        rx_total, tx_total = 0, 0
        try:
            with open("/proc/net/dev", "r", encoding="utf-8") as f:
                lines = f.readlines()[2:]
            for line in lines:
                parts = line.split(":")
                if len(parts) == 2:
                    iface = parts[0].strip()
                    if (
                        iface in ("lo", "virbr0")
                        or iface.startswith("veth")
                        or iface.startswith("docker")
                        or iface.startswith("br-")
                    ):
                        continue
                    vals = parts[1].split()
                    rx_total += int(vals[0])
                    tx_total += int(vals[8])
        except Exception as exc:
            logger.debug("Error reading /proc/net/dev: %s", exc)
        return rx_total, tx_total

    def _read_cpu_times(self) -> tuple[int, int]:
        """Read aggregate CPU total and idle jiffies from /proc/stat."""
        try:
            with open("/proc/stat", "r", encoding="utf-8") as f:
                first_line = f.readline().split()
            if first_line and first_line[0] == "cpu":
                values = [int(v) for v in first_line[1:]]
                idle = values[3] + (values[4] if len(values) > 4 else 0)
                total = sum(values)
                return total, idle
        except Exception as exc:
            logger.debug("Error reading /proc/stat: %s", exc)
        return 0, 0

    def _read_cpu_temp(self) -> float | None:
        """Read CPU package temperature in Celsius from /sys/class/thermal."""
        preferred_types = ("x86_pkg_temp", "k10temp", "coretemp")
        fallback_temps: list[float] = []
        preferred_temps: list[float] = []

        try:
            for zone_dir in sorted(glob.glob("/sys/class/thermal/thermal_zone*")):
                temp_path = os.path.join(zone_dir, "temp")
                type_path = os.path.join(zone_dir, "type")
                if not os.path.exists(temp_path):
                    continue
                try:
                    with open(temp_path, "r", encoding="utf-8") as tf:
                        raw_temp = int(tf.read().strip())
                    temp_c = round(raw_temp / 1000.0, 1)
                    if not (-10.0 <= temp_c <= 130.0):
                        continue
                    ztype = ""
                    if os.path.exists(type_path):
                        with open(type_path, "r", encoding="utf-8") as zf:
                            ztype = zf.read().strip()
                    if any(p in ztype for p in preferred_types):
                        preferred_temps.append(temp_c)
                    else:
                        fallback_temps.append(temp_c)
                except Exception:
                    continue
        except Exception:
            return None

        if preferred_temps:
            return max(preferred_temps)
        if fallback_temps:
            return max(fallback_temps)
        return None

    def _read_system_stats(self) -> dict:
        """Read memory usage, load average, uptime, and temperature."""
        mem_total_kb = 0
        mem_avail_kb = 0
        try:
            with open("/proc/meminfo", "r", encoding="utf-8") as f:
                for line in f:
                    if line.startswith("MemTotal:"):
                        mem_total_kb = int(line.split()[1])
                    elif line.startswith("MemAvailable:"):
                        mem_avail_kb = int(line.split()[1])
                    if mem_total_kb and mem_avail_kb:
                        break
        except Exception as exc:
            logger.debug("Error reading /proc/meminfo: %s", exc)

        mem_used_kb = max(0, mem_total_kb - mem_avail_kb)
        mem_pct = round((100.0 * mem_used_kb / mem_total_kb), 1) if mem_total_kb > 0 else 0.0

        load_1m = 0.0
        try:
            with open("/proc/loadavg", "r", encoding="utf-8") as f:
                load_1m = round(float(f.read().split()[0]), 2)
        except Exception:
            pass

        uptime_sec = 0
        try:
            with open("/proc/uptime", "r", encoding="utf-8") as f:
                uptime_sec = int(float(f.read().split()[0]))
        except Exception:
            pass

        return {
            "cpu_pct": round(self.cpu_pct, 1),
            "temp_c": self._read_cpu_temp(),
            "mem_used_gb": round(mem_used_kb / (1024 * 1024), 2),
            "mem_total_gb": round(mem_total_kb / (1024 * 1024), 2),
            "mem_pct": mem_pct,
            "load_1m": load_1m,
            "uptime_sec": uptime_sec,
        }

    def _read_storage_stats(self) -> list[dict]:
        """Collect filesystem utilization deduplicated by underlying block device."""
        seen_devs: set[int] = set()
        results: list[dict] = []
        gib = 1024 ** 3

        for path in self.storage_paths:
            if not os.path.exists(path):
                continue
            try:
                st = os.stat(path)
                if st.st_dev in seen_devs:
                    continue
                seen_devs.add(st.st_dev)
                vfs = os.statvfs(path)
                total_bytes = vfs.f_blocks * vfs.f_frsize
                avail_bytes = vfs.f_bavail * vfs.f_frsize
                used_bytes = max(0, (vfs.f_blocks - vfs.f_bfree) * vfs.f_frsize)
                if total_bytes <= 0:
                    continue
                used_pct = round(100.0 * used_bytes / (used_bytes + avail_bytes), 1) if (used_bytes + avail_bytes) > 0 else 0.0
                results.append({
                    "path": path,
                    "used_gb": round(used_bytes / gib, 1),
                    "free_gb": round(avail_bytes / gib, 1),
                    "total_gb": round(total_bytes / gib, 1),
                    "pct": used_pct,
                })
            except Exception as exc:
                logger.debug("Error inspecting storage %s: %s", path, exc)
        return results

    def _check_services(self) -> tuple[dict[str, str], dict[str, int | None]]:
        """Probe local TCP listening ports and measure connection latency in ms."""
        statuses: dict[str, str] = {}
        latencies: dict[str, int | None] = {}
        for name, port in self.services_map.items():
            if not port:
                continue
            t0 = time.monotonic()
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=0.25):
                    dt_ms = max(1, int(round((time.monotonic() - t0) * 1000.0)))
                    statuses[name] = "online"
                    latencies[name] = dt_ms
            except Exception:
                statuses[name] = "offline"
                latencies[name] = None
        return statuses, latencies

    def _check_infra(self) -> list[dict]:
        """Probe enabled headless infrastructure services and VPN/mesh interfaces."""
        results: list[dict] = []
        for item in self.infra_specs:
            key = item.get("key", "")
            label = item.get("label", key)
            kind = item.get("type", "")
            ok = False
            if kind == "tcp":
                port = item.get("port")
                if port:
                    try:
                        with socket.create_connection(("127.0.0.1", int(port)), timeout=0.25):
                            ok = True
                    except Exception:
                        ok = False
            elif kind == "iface":
                iface = item.get("iface", "")
                if iface:
                    carrier_path = f"/sys/class/net/{iface}/carrier"
                    state_path = f"/sys/class/net/{iface}/operstate"
                    try:
                        if os.path.exists(carrier_path):
                            with open(carrier_path, "r", encoding="utf-8") as cf:
                                ok = cf.read().strip() == "1"
                        elif os.path.exists(state_path):
                            with open(state_path, "r", encoding="utf-8") as sf:
                                ok = sf.read().strip() in ("up", "unknown")
                    except Exception:
                        ok = False
            results.append({
                "key": key,
                "label": label,
                "status": "online" if ok else "offline",
            })
        return results

    def _sampling_loop(self) -> None:
        """Periodic background loop updating bandwidth, CPU, system stats, and services."""
        tick = 0
        while self.running:
            time.sleep(1.0)
            now = time.monotonic()
            dt = now - self.last_time
            if dt <= 0:
                continue

            current_rx, current_tx = self._read_net_bytes()
            rx_diff = current_rx - self.last_rx
            tx_diff = current_tx - self.last_tx

            cpu_total, cpu_idle = self._read_cpu_times()
            total_diff = cpu_total - self.last_cpu_total
            idle_diff = cpu_idle - self.last_cpu_idle
            cpu_pct = 0.0
            if total_diff > 0:
                cpu_pct = max(0.0, min(100.0, 100.0 * (total_diff - idle_diff) / total_diff))

            with self.lock:
                self.rx_rate = max(0.0, rx_diff / dt)
                self.tx_rate = max(0.0, tx_diff / dt)
                self.cpu_pct = cpu_pct
                self.last_rx = current_rx
                self.last_tx = current_tx
                self.last_cpu_total = cpu_total
                self.last_cpu_idle = cpu_idle
                self.last_time = now

            tick += 1
            if tick % 2 == 0:
                statuses, latencies = self._check_services()
                infra = self._check_infra()
                sys_stats = self._read_system_stats()
                with self.lock:
                    self.service_statuses = statuses
                    self.service_latencies = latencies
                    self.infra_statuses = infra
                    self.system_stats = sys_stats

            if tick >= 15:
                tick = 0
                storage = self._read_storage_stats()
                with self.lock:
                    self.storage_stats = storage

    def get_stats(self) -> dict:
        """Return a consistent telemetry snapshot."""
        with self.lock:
            total_svcs = len(self.service_statuses)
            online_svcs = sum(1 for st in self.service_statuses.values() if st == "online")
            return {
                "network": {
                    "down": format_speed(self.rx_rate),
                    "up": format_speed(self.tx_rate),
                    "raw_down": int(self.rx_rate),
                    "raw_up": int(self.tx_rate),
                },
                "system": dict(self.system_stats),
                "storage": list(self.storage_stats),
                "services": dict(self.service_statuses),
                "latencies": dict(self.service_latencies),
                "infra": list(self.infra_statuses),
                "summary": {
                    "online": online_svcs,
                    "total": total_svcs,
                },
            }


class StatsHandler(http.server.BaseHTTPRequestHandler):
    collector: MetricsCollector

    def do_GET(self) -> None:
        if self.path in ("/api/stats", "/api/stats/", "/stats"):
            data = self.collector.get_stats()
            body = json.dumps(data).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-cache, no-store, must-revalidate")
            self.end_headers()
            self.wfile.write(body)
        elif self.path in ("/healthz", "/health", "/ping"):
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"OK")
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, format: str, *args) -> None:
        # Keep systemd journal clean
        pass


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Server Dashboard Telemetry & Health API")
    parser.add_argument("--port", type=int, default=9095, help="HTTP listen port (default: 9095)")
    parser.add_argument("--bind", type=str, default="127.0.0.1", help="Bind IP address (default: 127.0.0.1)")
    parser.add_argument(
        "--services",
        type=str,
        default="{}",
        help="JSON string mapping service keys to local TCP ports",
    )
    parser.add_argument(
        "--paths",
        type=str,
        default='["/"]',
        help="JSON array of storage paths to monitor",
    )
    parser.add_argument(
        "--infra",
        type=str,
        default="[]",
        help="JSON array of headless infrastructure checks",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        services_map = json.loads(args.services)
    except json.JSONDecodeError as exc:
        logger.error("Failed to parse --services JSON: %s", exc)
        services_map = {}

    try:
        storage_paths = json.loads(args.paths)
    except json.JSONDecodeError as exc:
        logger.error("Failed to parse --paths JSON: %s", exc)
        storage_paths = ["/"]

    try:
        infra_specs = json.loads(args.infra)
    except json.JSONDecodeError as exc:
        logger.error("Failed to parse --infra JSON: %s", exc)
        infra_specs = []

    collector = MetricsCollector(services_map, storage_paths, infra_specs)
    StatsHandler.collector = collector

    server_address = (args.bind, args.port)
    httpd = http.server.ThreadingHTTPServer(server_address, StatsHandler)
    logger.info("Dashboard Telemetry API listening on http://%s:%d", args.bind, args.port)

    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        collector.running = False
        httpd.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
