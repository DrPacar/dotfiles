#!/usr/bin/env python3
"""
server-supervisor: declarative liveness supervision for server services.

Replaces the former per-service watchdog scripts with a single engine driven by
the `server.services.<name>.health` registry:

  * `run`            Periodic pass (systemd timer). Probes every registered
                     service, restarts units after sustained probe failures
                     (with grace period, cooldown and a restart circuit
                     breaker), revives units stuck in systemd's `failed` state
                     with exponential backoff, and sends deduplicated alerts
                     plus recovery notifications.
  * `unit-failed U`  Event hook (OnFailure= template). Records the incident for
                     the owning service and alerts immediately, including the
                     tail of the unit's journal.
  * `status`         Human readable (or --json) overview of the last pass.
  * `state KEY`      Print a single service state word (for ctl scripts).
  * `check`          Health verification for `server-check`.
  * `reset [KEY]`    Clear incidents / circuit breakers after manual repair.

Design notes:
  * systemd owns crash recovery (Restart=, StartLimit*, OnFailure=). The
    supervisor only acts on what systemd cannot see: hung-but-running services
    and units that exhausted their start limit.
  * Deliberately stopped units (inactive, not failed) are never touched.
  * Nothing runs while the system is booting/shutting down or while
    switch-to-configuration is active. The switch lock is only *inspected*
    via /proc/locks and never taken, because switch-to-configuration acquires
    it non-blockingly and would abort the deployment otherwise.
  * Dependencies (`dependsOn`) suppress restarts and alerts of dependents
    while a dependency is unhealthy (e.g. Immich while PostgreSQL is down).
"""

from __future__ import annotations

import argparse
import concurrent.futures
import contextlib
import fcntl
import json
import os
import random
import socket
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request
from typing import Any

STATE_VERSION = 2
JOURNAL_SOCKET = "/run/systemd/journal/socket"
SWITCH_LOCK = "/run/nixos/switch-to-configuration.lock"

# Service states (ordered roughly by severity for display)
HEALTHY = "healthy"
STARTING = "starting"
DEGRADED = "degraded"
FAILED = "failed"
BLOCKED = "blocked"
STOPPED = "stopped"
PAUSED = "paused"
UNKNOWN = "unknown"

UNHEALTHY_STATES = {DEGRADED, FAILED, BLOCKED, PAUSED}

TAG_CRITICAL = "rotating_light"
TAG_WARNING = "warning"
TAG_RECOVERED = "white_check_mark"


# =============================================================================
# Logging (native journal protocol with structured SERVER_SERVICE field)
# =============================================================================

_journal_sock: socket.socket | None = None


def log(message: str, service: str | None = None, priority: int = 6) -> None:
    """Log to the journal with a SERVER_SERVICE field so ctl scripts can filter
    with `journalctl SERVER_SERVICE=<key>`; falls back to stderr."""
    global _journal_sock
    prefix = f"[{service}] " if service else ""
    fields = [
        f"MESSAGE={prefix}{message}",
        f"PRIORITY={priority}",
        "SYSLOG_IDENTIFIER=server-supervisor",
    ]
    if service:
        fields.append(f"SERVER_SERVICE={service}")
    payload = ("\n".join(f.replace("\n", " ") for f in fields) + "\n").encode()
    try:
        if _journal_sock is None:
            _journal_sock = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
        _journal_sock.sendto(payload, JOURNAL_SOCKET)
        if sys.stderr.isatty():
            print(f"{prefix}{message}", file=sys.stderr)
    except OSError:
        print(f"{prefix}{message}", file=sys.stderr)


# =============================================================================
# State handling
# =============================================================================


class StateStore:
    """JSON state persisted in the runtime directory, guarded by flock."""

    def __init__(self, runtime_dir: str) -> None:
        self.runtime_dir = runtime_dir
        self.path = os.path.join(runtime_dir, "state.json")
        self.lock_path = os.path.join(runtime_dir, "lock")
        self._lock_fd: int | None = None
        self.data: dict[str, Any] = {}

    @contextlib.contextmanager
    def locked(self, timeout: float = 120.0):
        os.makedirs(self.runtime_dir, mode=0o755, exist_ok=True)
        fd = os.open(self.lock_path, os.O_RDWR | os.O_CREAT, 0o600)
        deadline = time.monotonic() + timeout
        while True:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() > deadline:
                    os.close(fd)
                    raise TimeoutError("timed out waiting for supervisor state lock") from None
                time.sleep(0.5)
        self._lock_fd = fd
        try:
            self.load()
            yield self
            self.save()
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
            self._lock_fd = None

    def load(self) -> None:
        try:
            with open(self.path, encoding="utf-8") as fh:
                data = json.load(fh)
            if data.get("version") != STATE_VERSION:
                data = {}
        except (OSError, ValueError):
            data = {}
        data.setdefault("version", STATE_VERSION)
        data.setdefault("services", {})
        data.setdefault("units", {})
        self.data = data

    def save(self) -> None:
        tmp = self.path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(self.data, fh, indent=2, sort_keys=True)
        os.chmod(tmp, 0o644)
        os.replace(tmp, self.path)

    def read_only(self) -> dict[str, Any]:
        self.load()
        return self.data

    def service(self, key: str) -> dict[str, Any]:
        svc = self.data["services"].setdefault(key, {})
        svc.setdefault("state", UNKNOWN)
        svc.setdefault("fails", {})
        svc.setdefault("restarts", [])
        svc.setdefault("incident", None)
        return svc

    def unit(self, name: str) -> dict[str, Any]:
        return self.data["units"].setdefault(name, {})


# =============================================================================
# systemd helpers
# =============================================================================

UNIT_PROPERTIES = [
    "Id",
    "LoadState",
    "ActiveState",
    "SubState",
    "Result",
    "ActiveEnterTimestampMonotonic",
    "NRestarts",
]


def systemctl(*args: str, check: bool = False, timeout: float = 60.0) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["systemctl", *args],
        capture_output=True,
        text=True,
        check=check,
        timeout=timeout,
    )


def unit_properties(units: list[str]) -> dict[str, dict[str, str]]:
    """Fetch properties for all units in one systemctl call."""
    result: dict[str, dict[str, str]] = {}
    if not units:
        return result
    proc = systemctl("show", "--property=" + ",".join(UNIT_PROPERTIES), "--", *units)
    blocks = proc.stdout.strip("\n").split("\n\n")
    for unit, block in zip(units, blocks, strict=False):
        props: dict[str, str] = {}
        for line in block.splitlines():
            key, _, value = line.partition("=")
            props[key] = value
        result[unit] = props
    for unit in units:
        result.setdefault(unit, {"LoadState": "not-found", "ActiveState": "inactive"})
    return result


def queued_job_units() -> set[str]:
    proc = systemctl("list-jobs", "--no-legend", "--plain")
    units = set()
    for line in proc.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            units.add(parts[1])
    return units


def monotonic_usec() -> int:
    return int(time.clock_gettime(time.CLOCK_MONOTONIC) * 1_000_000)


def active_age_seconds(props: dict[str, str]) -> float | None:
    try:
        entered = int(props.get("ActiveEnterTimestampMonotonic", "0"))
    except ValueError:
        return None
    if entered <= 0:
        return None
    return max(0.0, (monotonic_usec() - entered) / 1_000_000)


def journal_tail(unit: str, lines: int, invocation: str | None = None) -> str:
    """Last journal lines of a unit; with an invocation id only those of the
    failed run (service output plus systemd's own messages about it)."""
    if lines <= 0:
        return ""
    if invocation:
        selector = [f"_SYSTEMD_INVOCATION_ID={invocation}", "+", f"INVOCATION_ID={invocation}"]
    else:
        selector = ["--unit", unit]
    try:
        proc = subprocess.run(
            ["journalctl", *selector, "--lines", str(lines), "--no-pager", "--output", "cat", "--boot"],
            capture_output=True,
            text=True,
            timeout=15,
        )
        return proc.stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def system_is_settled() -> tuple[bool, str]:
    proc = systemctl("is-system-running")
    state = proc.stdout.strip()
    if state not in ("running", "degraded"):
        return False, f"system state is '{state}'"
    if switch_in_progress():
        return False, "switch-to-configuration is in progress"
    return True, state


def switch_in_progress() -> bool:
    """Detect an active switch-to-configuration without touching its lock.

    switch-to-configuration takes an exclusive *non-blocking* flock; holding
    the lock even briefly would abort a concurrent deployment, so we only
    inspect /proc/locks for a FLOCK on the lock file's inode."""
    try:
        st = os.stat(SWITCH_LOCK)
    except OSError:
        return False
    ident = f"{os.major(st.st_dev):02x}:{os.minor(st.st_dev):02x}:{st.st_ino}"
    try:
        with open("/proc/locks", encoding="ascii") as fh:
            for line in fh:
                fields = line.split()
                if len(fields) >= 6 and fields[1] == "FLOCK" and fields[5] == ident:
                    return True
    except OSError:
        return False
    return False


# =============================================================================
# Probes
# =============================================================================


def probe_http(p: dict[str, Any]) -> tuple[bool, str]:
    url = p["url"]
    method = p.get("method", "GET")
    req = urllib.request.Request(url, method=method, headers={"User-Agent": "server-supervisor"})

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):  # noqa: D401
            return None

    handlers: list[Any] = [urllib.request.ProxyHandler({})]
    if not p.get("followRedirects", True):
        handlers.append(NoRedirect())
    opener = urllib.request.build_opener(*handlers)

    try:
        with opener.open(req, timeout=p["timeout"]) as resp:
            status = resp.status
            body = resp.read(65536).decode("utf-8", "replace") if method != "HEAD" else ""
    except urllib.error.HTTPError as exc:
        status = exc.code
        try:
            body = exc.read(65536).decode("utf-8", "replace")
        except OSError:
            body = ""
    except (urllib.error.URLError, OSError, ValueError) as exc:
        reason = getattr(exc, "reason", exc)
        return False, f"{url}: {reason}"

    expected = p.get("expectStatus") or []
    if expected:
        if status not in expected:
            return False, f"{url}: HTTP {status} (expected {', '.join(map(str, expected))})"
    elif not 200 <= status < 400:
        return False, f"{url}: HTTP {status}"

    needle = p.get("expectBody")
    if needle and needle not in body:
        return False, f"{url}: response body does not contain {needle!r}"
    return True, f"HTTP {status}"


def probe_tcp(p: dict[str, Any]) -> tuple[bool, str]:
    host, port = p["host"], int(p["port"])
    try:
        with socket.create_connection((host, port), timeout=p["timeout"]):
            return True, f"{host}:{port} accepting connections"
    except OSError as exc:
        return False, f"{host}:{port}: {exc.strerror or exc}"


def probe_dns(p: dict[str, Any]) -> tuple[bool, str]:
    host, port, name = p["host"], int(p["port"] or 53), p["query"]
    qtype = {"A": 1, "AAAA": 28}[p.get("queryType", "A")]
    txid = random.randint(0, 0xFFFF)
    header = struct.pack(">HHHHHH", txid, 0x0100, 1, 0, 0, 0)
    qname = b"".join(bytes([len(label)]) + label.encode("idna") for label in name.rstrip(".").split(".")) + b"\x00"
    packet = header + qname + struct.pack(">HH", qtype, 1)
    family = socket.AF_INET6 if ":" in host else socket.AF_INET
    try:
        with socket.socket(family, socket.SOCK_DGRAM) as sock:
            sock.settimeout(p["timeout"])
            sock.sendto(packet, (host, port))
            data, _ = sock.recvfrom(4096)
    except OSError as exc:
        return False, f"DNS {name} @{host}:{port}: {exc.strerror or exc}"
    if len(data) < 12:
        return False, f"DNS {name} @{host}:{port}: truncated response"
    rid, flags, _qd, ancount, _ns, _ar = struct.unpack(">HHHHHH", data[:12])
    rcode = flags & 0x000F
    if rid != txid:
        return False, f"DNS {name} @{host}:{port}: transaction id mismatch"
    if rcode != 0:
        return False, f"DNS {name} @{host}:{port}: rcode {rcode}"
    if ancount == 0:
        return False, f"DNS {name} @{host}:{port}: empty answer"
    return True, f"DNS {name} resolved ({ancount} answers)"


def probe_command(p: dict[str, Any]) -> tuple[bool, str]:
    cmd = p["command"]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=p["timeout"])
    except subprocess.TimeoutExpired:
        return False, f"`{cmd[0]}` timed out after {p['timeout']}s"
    except OSError as exc:
        return False, f"`{cmd[0]}`: {exc}"
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip().splitlines()
        tail = detail[-1] if detail else ""
        return False, f"`{os.path.basename(cmd[0])}` exited {proc.returncode}" + (f": {tail}" if tail else "")
    return True, "command succeeded"


PROBES = {"http": probe_http, "tcp": probe_tcp, "dns": probe_dns, "command": probe_command}


def run_probe(p: dict[str, Any]) -> tuple[bool, str]:
    try:
        return PROBES[p["type"]](p)
    except Exception as exc:  # pragma: no cover - defensive
        return False, f"probe error: {exc}"


# =============================================================================
# Notifications
# =============================================================================


class Notifier:
    """Dispatch alerts through the service's own handler when it defines one
    (null = global supervisor handler, "" = alerts disabled for the service)."""

    def __init__(self, cfg: dict[str, Any]) -> None:
        self.default_bin = cfg.get("notifyBin") or ""
        self.service_bins = {s["key"]: s.get("notifyBin") for s in cfg["services"]}

    def handler_for(self, service: str | None) -> str:
        if service is not None:
            override = self.service_bins.get(service)
            if override is not None:
                return override
        return self.default_bin

    def send(self, message: str, tag: str, service: str | None = None) -> None:
        log(f"ALERT ({tag}): {message}", service, priority=4 if tag != TAG_RECOVERED else 5)
        handler = self.handler_for(service)
        if not handler:
            return
        if not os.access(handler, os.X_OK):
            log(f"notification handler {handler} is not executable", service, priority=3)
            return
        try:
            subprocess.run([handler, message, tag], timeout=30, check=True, capture_output=True)
        except (OSError, subprocess.SubprocessError) as exc:
            log(f"notification handler failed: {exc}", service, priority=3)


# =============================================================================
# Supervisor
# =============================================================================


def fmt_duration(seconds: float) -> str:
    seconds = int(max(0, seconds))
    if seconds < 90:
        return f"{seconds}s"
    minutes = seconds // 60
    if minutes < 90:
        return f"{minutes}m"
    hours, minutes = divmod(minutes, 60)
    if hours < 48:
        return f"{hours}h{minutes:02d}m"
    return f"{hours // 24}d{hours % 24:02d}h"


class Supervisor:
    def __init__(self, cfg: dict[str, Any], store: StateStore) -> None:
        self.cfg = cfg
        self.settings = cfg["settings"]
        self.services: list[dict[str, Any]] = cfg["services"]
        self.by_key = {s["key"]: s for s in self.services}
        self.store = store
        self.notifier = Notifier(cfg)
        self.dry_run = False

    # -- helpers -------------------------------------------------------------

    def owner_of(self, unit: str) -> dict[str, Any] | None:
        for svc in self.services:
            if unit in svc["units"] or unit in svc["notifyUnits"]:
                return svc
        return None

    def open_incident(self, key: str, reason: str, tag: str, now: float, alert: bool = True) -> None:
        st = self.store.service(key)
        svc = self.by_key[key]
        if st["incident"] is None:
            st["incident"] = {"since": now, "reason": reason, "alertedAt": None}
        inc = st["incident"]
        inc["reason"] = reason
        if not alert:
            return
        reminder = self.settings["reminderIntervalSec"]
        due = inc["alertedAt"] is None or (reminder > 0 and now - inc["alertedAt"] >= reminder)
        if due:
            prefix = "" if inc["alertedAt"] is None else f"(still unhealthy for {fmt_duration(now - inc['since'])}) "
            self.notifier.send(f"{svc['name']}: {prefix}{reason}", tag, key)
            inc["alertedAt"] = now

    def close_incident(self, key: str, now: float) -> None:
        st = self.store.service(key)
        inc = st["incident"]
        if inc is None:
            return
        svc = self.by_key[key]
        if inc.get("alertedAt") is not None:
            self.notifier.send(
                f"{svc['name']}: recovered and healthy again (incident lasted {fmt_duration(now - inc['since'])}).",
                TAG_RECOVERED,
                key,
            )
        else:
            log(f"incident resolved before alerting: {inc['reason']}", key)
        st["incident"] = None

    def restart(self, key: str, unit: str, reason: str) -> None:
        log(f"restarting {unit}: {reason}", key, priority=4)
        if self.dry_run:
            return
        proc = systemctl("restart", "--no-block", unit)
        if proc.returncode != 0:
            log(f"systemctl restart {unit} failed: {proc.stderr.strip()}", key, priority=3)

    def revive(self, key: str, unit: str) -> None:
        log(f"reviving failed unit {unit} (reset-failed + start)", key, priority=4)
        if self.dry_run:
            return
        systemctl("reset-failed", unit)
        proc = systemctl("start", "--no-block", unit)
        if proc.returncode != 0:
            log(f"systemctl start {unit} failed: {proc.stderr.strip()}", key, priority=3)

    # -- event hook ----------------------------------------------------------

    def unit_failed(self, unit: str) -> int:
        now = time.time()
        # systemd hands the outcome of the failed run to OnFailure= units; the
        # unit's live properties may already describe a newer (restarted) run.
        result = os.environ.get("MONITOR_SERVICE_RESULT") or unit_properties([unit]).get(unit, {}).get("Result", "unknown")
        exit_code = os.environ.get("MONITOR_EXIT_CODE")
        exit_status = os.environ.get("MONITOR_EXIT_STATUS")
        if exit_code and exit_status and result != "start-limit-hit":
            result = f"{result}, {exit_code} {exit_status}"
        invocation = os.environ.get("MONITOR_INVOCATION_ID")
        # A start-limit hit carries no useful output itself; show the unit's recent history.
        if result.startswith("start-limit-hit"):
            invocation = None
        tail = journal_tail(unit, self.settings["journalLines"], invocation)
        svc = self.owner_of(unit)
        details = f"\n\n{tail}" if tail else ""

        if svc is None:
            self.notifier.send(f"{unit} entered failed state (result: {result}).{details}", TAG_CRITICAL)
            return 0

        key = svc["key"]
        st = self.store.service(key)
        ust = self.store.unit(unit)
        ust["failedAt"] = now
        ust.setdefault("reviveAttempts", 0)

        if unit in svc["notifyUnits"]:
            last = ust.get("alertedAt")
            window = self.settings["reminderIntervalSec"]
            if last is None or ust.get("resolved", True) or (window > 0 and now - last >= window):
                self.notifier.send(f"{svc['name']}: {unit} failed (result: {result}).{details}", TAG_CRITICAL, key)
                ust["alertedAt"] = now
            ust["resolved"] = False
            return 0

        recovery = self.settings["failedRecovery"]
        hint = (
            f" Automatic revival in {fmt_duration(recovery['initialDelaySec'])}."
            if recovery["enable"] and svc["autoRestart"]
            else ""
        )
        what = (
            "entered failed state after exhausting its restart limit"
            if result.startswith("start-limit-hit")
            else "entered failed state"
        )
        if self.dependency_blocker(svc) is None:
            self.open_incident(key, f"{unit} {what} (result: {result}).{hint}{details}", TAG_CRITICAL, now)
        else:
            self.open_incident(key, f"{unit} failed while a dependency is unhealthy", TAG_WARNING, now, alert=False)
        st["state"] = FAILED
        return 0

    # -- periodic pass -------------------------------------------------------

    def dependency_blocker(self, svc: dict[str, Any]) -> str | None:
        for dep in svc["dependsOn"]:
            dep_state = self.store.service(dep)["state"]
            if dep_state in UNHEALTHY_STATES or dep_state == STARTING:
                return dep
        return None

    def run(self) -> int:
        settled, reason = system_is_settled()
        if not settled:
            log(f"skipping pass: {reason}")
            return 0

        now = time.time()
        all_units = sorted({u for s in self.services for u in s["units"] + s["notifyUnits"] + s["requireActive"]}
                           | {u for s in self.services for p in s["probes"] for u in p["requireActive"] + [p["unit"]]})
        props = unit_properties(all_units)
        jobs = queued_job_units()

        # Run every eligible probe concurrently up front.
        probe_jobs: dict[tuple[str, int], concurrent.futures.Future] = {}
        with concurrent.futures.ThreadPoolExecutor(max_workers=self.settings["probeConcurrency"]) as pool:
            for svc in self.services:
                for idx, p in enumerate(svc["probes"]):
                    gates = [p["unit"], *p["requireActive"], *svc["requireActive"]]
                    if all(props[u].get("ActiveState") == "active" and u not in jobs for u in gates):
                        probe_jobs[(svc["key"], idx)] = pool.submit(run_probe, p)
            probe_results = {k: f.result() for k, f in probe_jobs.items()}

        for svc in self.services:  # already topologically sorted by Nix
            try:
                self.evaluate(svc, props, jobs, probe_results, now)
            except Exception as exc:  # keep supervising the rest
                log(f"evaluation error: {exc!r}", svc["key"], priority=3)

        # Drop state of services that are no longer configured.
        for stale in set(self.store.data["services"]) - set(self.by_key):
            del self.store.data["services"][stale]
        known_units = {u for s in self.services for u in s["units"] + s["notifyUnits"]}
        for stale in set(self.store.data["units"]) - known_units:
            del self.store.data["units"][stale]

        self.store.data["lastRun"] = now
        return 0

    def evaluate(
        self,
        svc: dict[str, Any],
        props: dict[str, dict[str, str]],
        jobs: set[str],
        probe_results: dict[tuple[str, int], tuple[bool, str]],
        now: float,
    ) -> None:
        key = svc["key"]
        st = self.store.service(key)
        st["checkedAt"] = now
        st["details"] = []
        recovery = self.settings["failedRecovery"]

        # 1. Notify-only units: resolve once they succeed again.
        for unit in svc["notifyUnits"]:
            ust = self.store.unit(unit)
            p = props[unit]
            if not ust.get("resolved", True) and p.get("ActiveState") != "failed" and p.get("Result") == "success":
                ust["resolved"] = True
                self.notifier.send(f"{svc['name']}: {unit} completed successfully again.", TAG_RECOVERED, key)

        if not svc["units"]:
            st["state"] = HEALTHY
            return

        blocker = self.dependency_blocker(svc)

        # 2. Units in systemd's failed state (start limit exhausted).
        failed_units = [u for u in svc["units"] if props[u].get("ActiveState") == "failed"]
        if failed_units:
            st["state"] = BLOCKED if blocker else FAILED
            st["details"] = [f"{u}: failed ({props[u].get('Result', '?')})" for u in failed_units]
            if blocker:
                self.open_incident(key, f"{', '.join(failed_units)} failed while dependency '{blocker}' is unhealthy",
                                   TAG_WARNING, now, alert=False)
                return
            self.open_incident(key, f"{', '.join(failed_units)} in failed state", TAG_CRITICAL, now)
            if not (recovery["enable"] and svc["autoRestart"]):
                return
            for unit in failed_units:
                ust = self.store.unit(unit)
                attempts = ust.get("reviveAttempts", 0)
                delay = min(recovery["initialDelaySec"] * (2 ** attempts), recovery["maxDelaySec"])
                since = ust.get("lastReviveAt") or ust.get("failedAt") or now
                if "failedAt" not in ust:
                    ust["failedAt"] = now
                if now - since >= delay:
                    self.revive(key, unit)
                    ust["reviveAttempts"] = attempts + 1
                    ust["lastReviveAt"] = now
                else:
                    st["details"].append(f"{unit}: next revival in {fmt_duration(delay - (now - since))}")
            return

        # 3. Crash loops: systemd keeps restarting (possibly forever, e.g. with
        #    StartLimitIntervalSec=0), so the unit never reaches `failed`.
        loop_cfg = self.settings["crashLoop"]
        looping = []
        for unit in svc["units"]:
            ust = self.store.unit(unit)
            try:
                nr = int(props[unit].get("NRestarts", "0") or 0)
            except ValueError:
                nr = 0
            prev = ust.get("nrestarts")
            times = [t for t in ust.get("restartTimes", []) if now - t < loop_cfg["windowSec"]]
            if prev is not None and nr > prev:
                times += [now] * min(nr - prev, 100)
            ust["nrestarts"] = nr
            ust["restartTimes"] = times
            if len(times) >= loop_cfg["restarts"]:
                looping.append((unit, len(times)))
        if looping:
            st["state"] = BLOCKED if blocker else DEGRADED
            desc = ", ".join(f"{u} ({n} restarts)" for u, n in looping)
            st["details"] = [f"crash loop: {desc} within {fmt_duration(loop_cfg['windowSec'])}"]
            self.open_incident(
                key,
                f"crash-looping: {desc} within {fmt_duration(loop_cfg['windowSec'])}. systemd keeps restarting; "
                f"check `journalctl -u {looping[0][0]}`.",
                TAG_CRITICAL,
                now,
                alert=blocker is None,
            )
            return

        # 4. Deliberately stopped or transitioning units.
        states = {u: props[u].get("ActiveState", "unknown") for u in svc["units"]}
        if any(props[u].get("LoadState") == "not-found" for u in svc["units"]):
            st["state"] = UNKNOWN
            st["details"] = [f"{u}: not loaded" for u in svc["units"] if props[u].get("LoadState") == "not-found"]
            return
        if any(s in ("activating", "deactivating", "reloading", "refreshing") for s in states.values()) or any(
            u in jobs for u in svc["units"]
        ):
            st["state"] = STARTING
            st["details"] = [f"{u}: {s}" for u, s in states.items() if s != "active"]
            return
        if any(s != "active" for s in states.values()):
            st["state"] = STOPPED
            st["fails"] = {}
            st["details"] = [f"{u}: {s}" for u, s in states.items() if s != "active"]
            return

        gates_down = [u for u in svc["requireActive"] if props[u].get("ActiveState") != "active"]
        if gates_down:
            st["state"] = BLOCKED
            st["fails"] = {}
            st["details"] = [f"waiting for {u}" for u in gates_down]
            return

        # 5. Liveness probes.
        failing: list[tuple[dict[str, Any], str, int]] = []
        in_grace = False
        for idx, p in enumerate(svc["probes"]):
            name = p["name"]
            res = probe_results.get((key, idx))
            if res is None:  # gated off (probe-level requireActive)
                st["fails"].pop(name, None)
                continue
            ok, msg = res
            if ok:
                st["fails"].pop(name, None)
                continue
            age = active_age_seconds(props[p["unit"]])
            if age is not None and age < svc["startGraceSec"]:
                in_grace = True
                st["details"].append(f"{name}: {msg} (start grace {fmt_duration(svc['startGraceSec'] - age)} left)")
                continue
            count = st["fails"].get(name, 0) + 1
            st["fails"][name] = count
            st["details"].append(f"{name}: {msg} ({count}/{svc['failureThreshold']})")
            failing.append((p, msg, count))

        if not failing:
            if in_grace:
                st["state"] = STARTING
                return
            st["state"] = HEALTHY
            self.close_incident(key, now)
            # Only a healthy service resets the revival backoff; a unit that keeps
            # failing right after each revival must back off exponentially.
            for unit in svc["units"]:
                ust = self.store.unit(unit)
                for k in ("reviveAttempts", "lastReviveAt", "failedAt"):
                    ust.pop(k, None)
            # Expire old restart history so the circuit breaker re-arms.
            window = self.settings["restartWindowSec"]
            st["restarts"] = [t for t in st["restarts"] if now - t < window]
            return

        if blocker:
            st["state"] = BLOCKED
            st["details"].insert(0, f"dependency '{blocker}' is unhealthy; not acting")
            st["fails"] = {}
            return

        st["state"] = DEGRADED
        breached = [(p, msg) for p, msg, count in failing if count >= svc["failureThreshold"]]
        if not breached:
            return

        # 6. Threshold breached: restart (with cooldown + circuit breaker) and alert.
        window = self.settings["restartWindowSec"]
        st["restarts"] = [t for t in st["restarts"] if now - t < window]
        reasons = "; ".join(f"{p['name']}: {msg}" for p, msg in breached)
        threshold = svc["failureThreshold"]

        if not svc["autoRestart"]:
            self.open_incident(key, f"unhealthy for {threshold} consecutive checks ({reasons}).", TAG_CRITICAL, now)
            return

        if len(st["restarts"]) >= self.settings["maxProbeRestarts"]:
            st["state"] = PAUSED
            # Escalation always produces exactly one fresh alert, even when the
            # incident itself was already announced when the restarts began.
            inc = st["incident"]
            if inc is not None and not inc.get("escalated"):
                inc["alertedAt"] = None
            self.open_incident(
                key,
                f"still unhealthy after {len(st['restarts'])} automatic restarts within "
                f"{fmt_duration(window)} ({reasons}). Automatic restarts paused until the window expires - "
                f"manual intervention required (`server-supervisor reset {key}` re-arms them immediately).",
                TAG_CRITICAL,
                now,
            )
            st["incident"]["escalated"] = True
            return

        last = st["restarts"][-1] if st["restarts"] else 0
        cooldown = self.settings["restartCooldownSec"]
        if now - last < cooldown:
            st["details"].append(f"restart cooldown: {fmt_duration(cooldown - (now - last))} left")
            return

        targets = sorted({p["unit"] for p, _ in breached})
        self.open_incident(
            key,
            f"unhealthy for {threshold} consecutive checks ({reasons}). Restarting {', '.join(targets)}.",
            TAG_CRITICAL,
            now,
        )
        for unit in targets:
            self.restart(key, unit, reasons)
        st["restarts"].append(now)
        st["fails"] = {}

    # -- maintenance ---------------------------------------------------------

    def reset(self, key: str | None) -> int:
        keys = [key] if key else list(self.by_key)
        for k in keys:
            if k not in self.by_key:
                print(f"unknown service '{k}'", file=sys.stderr)
                return 2
            st = self.store.service(k)
            st.update({"fails": {}, "restarts": [], "incident": None, "state": UNKNOWN})
            for unit in self.by_key[k]["units"] + self.by_key[k]["notifyUnits"]:
                self.store.data["units"].pop(unit, None)
            log("state reset by administrator", k)
        print(f"reset {', '.join(keys)}")
        return 0


# =============================================================================
# Presentation
# =============================================================================

STATE_COLORS = {
    HEALTHY: "\033[0;32m",
    STARTING: "\033[0;36m",
    STOPPED: "\033[0;37m",
    DEGRADED: "\033[0;33m",
    BLOCKED: "\033[0;33m",
    FAILED: "\033[0;31m",
    PAUSED: "\033[0;31m",
    UNKNOWN: "\033[0;37m",
}


def print_status(cfg: dict[str, Any], data: dict[str, Any], as_json: bool, only: str | None) -> int:
    services = [s for s in cfg["services"] if only is None or s["key"] == only]
    if only and not services:
        print(f"unknown service '{only}'", file=sys.stderr)
        return 2
    now = time.time()
    rows = []
    for svc in services:
        st = data.get("services", {}).get(svc["key"], {})
        rows.append({
            "key": svc["key"],
            "name": svc["name"],
            "state": st.get("state", UNKNOWN),
            "checkedAt": st.get("checkedAt"),
            "details": st.get("details", []),
            "incident": st.get("incident"),
            "restarts": len([t for t in st.get("restarts", []) if now - t < cfg["settings"]["restartWindowSec"]]),
            "units": svc["units"],
            "probes": [p["name"] for p in svc["probes"]],
        })
    if as_json:
        json.dump({"lastRun": data.get("lastRun"), "services": rows}, sys.stdout, indent=2)
        print()
        return 0

    tty = sys.stdout.isatty()
    bold, reset = ("\033[1m", "\033[0m") if tty else ("", "")
    last = data.get("lastRun")
    print(f"{bold}server-supervisor{reset}  last pass: {fmt_duration(now - last) + ' ago' if last else 'never'}")
    width = max((len(r["name"]) for r in rows), default=10)
    for r in rows:
        color = STATE_COLORS.get(r["state"], "") if tty else ""
        line = f"  {r['name']:<{width}}  {color}{r['state']:<9}{reset}"
        if r["restarts"]:
            line += f"  restarts(1h)={r['restarts']}"
        if r["incident"]:
            line += f"  incident since {fmt_duration(now - r['incident']['since'])}"
        print(line)
        for d in r["details"]:
            print(f"  {'':<{width}}    - {d}")
    return 0


def check(cfg: dict[str, Any], data: dict[str, Any]) -> int:
    ok = True
    timer = systemctl("is-active", "server-supervisor.timer").stdout.strip()
    if timer == "active":
        print("[PASS] server-supervisor.timer is active")
    else:
        print(f"[FAIL] server-supervisor.timer is {timer}")
        ok = False
    last = data.get("lastRun")
    max_age = cfg["settings"]["intervalSec"] * 3 + 120
    if last and time.time() - last <= max_age:
        print(f"[PASS] last supervision pass {fmt_duration(time.time() - last)} ago")
    else:
        print(f"[FAIL] no supervision pass within the last {fmt_duration(max_age)}")
        ok = False
    for svc in cfg["services"]:
        if not svc["units"]:
            continue
        st = data.get("services", {}).get(svc["key"], {})
        state = st.get("state", UNKNOWN)
        if state in UNHEALTHY_STATES:
            print(f"[FAIL] {svc['name']}: {state} - " + "; ".join(st.get("details", [])))
            ok = False
        elif state == STOPPED:
            print(f"[WARN] {svc['name']}: stopped")
        else:
            print(f"[PASS] {svc['name']}: {state}")
    return 0 if ok else 1


# =============================================================================
# Entrypoint
# =============================================================================


def main() -> int:
    parser = argparse.ArgumentParser(prog="server-supervisor", description=__doc__.split("\n\n")[0])
    parser.add_argument("--config", default=os.environ.get("SUPERVISOR_CONFIG"), help=argparse.SUPPRESS)
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_run = sub.add_parser("run", help="perform one supervision pass")
    p_run.add_argument("--dry-run", action="store_true", help="probe and log, but never restart units")
    p_fail = sub.add_parser("unit-failed", help="OnFailure= hook")
    p_fail.add_argument("unit")
    p_status = sub.add_parser("status", help="show supervision state")
    p_status.add_argument("service", nargs="?")
    p_status.add_argument("--json", action="store_true")
    p_state = sub.add_parser("state", help="print the state word of one service")
    p_state.add_argument("service")
    sub.add_parser("check", help="health verification for server-check")
    p_reset = sub.add_parser("reset", help="clear incidents and re-arm automatic restarts")
    p_reset.add_argument("service", nargs="?")
    args = parser.parse_args()

    if not args.config:
        print("SUPERVISOR_CONFIG is not set", file=sys.stderr)
        return 2
    with open(args.config, encoding="utf-8") as fh:
        cfg = json.load(fh)

    store = StateStore(cfg["runtimeDir"])

    if args.cmd in ("status", "state", "check"):
        data = store.read_only()
        if args.cmd == "status":
            return print_status(cfg, data, args.json, args.service)
        if args.cmd == "state":
            if args.service not in {s["key"] for s in cfg["services"]}:
                print("unknown")
                return 2
            print(data.get("services", {}).get(args.service, {}).get("state", UNKNOWN))
            return 0
        return check(cfg, data)

    if os.geteuid() != 0:
        print(f"'{args.cmd}' must run as root", file=sys.stderr)
        return 1

    with store.locked():
        sup = Supervisor(cfg, store)
        if args.cmd == "run":
            sup.dry_run = args.dry_run
            return sup.run()
        if args.cmd == "unit-failed":
            return sup.unit_failed(args.unit)
        if args.cmd == "reset":
            return sup.reset(args.service)
    return 2


if __name__ == "__main__":
    sys.exit(main())
