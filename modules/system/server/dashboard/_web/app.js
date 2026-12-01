// =============================================================================
// Homelab Dashboard Frontend Controller
// =============================================================================

const STORAGE_KEYS = {
  pins: "dashboard.pinnedServices.v1",
  mode: "dashboard.linkMode.v1",
};

function loadJson(key, fallback) {
  try {
    const raw = localStorage.getItem(key);
    return raw ? JSON.parse(raw) : fallback;
  } catch {
    return fallback;
  }
}

function saveJson(key, val) {
  try {
    localStorage.setItem(key, JSON.stringify(val));
  } catch {
    // Ignore private-mode storage errors
  }
}

// -----------------------------------------------------------------------------
// Live Clock & Uptime Formatting
// -----------------------------------------------------------------------------
function updateClock() {
  const clockEl = document.getElementById("clock");
  if (clockEl) {
    clockEl.textContent = new Date().toTimeString().split(" ")[0];
  }
}
setInterval(updateClock, 1000);
updateClock();

function formatUptime(totalSeconds) {
  if (!Number.isFinite(totalSeconds) || totalSeconds <= 0) return "--";
  const days = Math.floor(totalSeconds / 86400);
  const hours = Math.floor((totalSeconds % 86400) / 3600);
  const mins = Math.floor((totalSeconds % 3600) / 60);
  if (days > 0) return `${days}d ${hours}h`;
  if (hours > 0) return `${hours}h ${mins}m`;
  return `${mins}m`;
}

// -----------------------------------------------------------------------------
// Smart URL Resolution & Link Mode
// -----------------------------------------------------------------------------
const currentHost = window.location.hostname;
const currentPort = window.location.port;
const protocol = window.location.protocol;
const portSuffix = currentPort && currentPort !== "80" && currentPort !== "443" ? `:${currentPort}` : "";
const isTailscale = currentHost.endsWith(".ts.net") || /^100\.(6[4-9]|[7-9]\d|1[0-1]\d|12[0-7])\./.test(currentHost);

let linkMode = localStorage.getItem(STORAGE_KEYS.mode) || "auto";
const linkModes = ["auto", "subdomain", "port"];
const linkModeLabels = { auto: "Auto", subdomain: "Subdomain", port: "Direkt-Port" };

function resolveServiceUrl(sub, targetDomain, port, forceMode = linkMode) {
  if (forceMode === "port" && port) {
    return `http://${currentHost}:${port}`;
  }
  if (forceMode === "auto" && isTailscale && port) {
    return `http://${currentHost}:${port}`;
  }
  if (currentHost === "localhost" || currentHost === "127.0.0.1") {
    return `${protocol}//${sub}.localhost${portSuffix}`;
  }
  if (targetDomain) {
    return `${protocol}//${sub}.${targetDomain}${portSuffix}`;
  }
  return `${protocol}//${sub}.${currentHost}${portSuffix}`;
}

function applyLinks() {
  const modeLabel = document.getElementById("linkModeLabel");
  if (modeLabel) {
    modeLabel.textContent = linkModeLabels[linkMode] || "Auto";
  }

  document.querySelectorAll("[data-subdomain]").forEach((el) => {
    const sub = el.getAttribute("data-subdomain");
    const port = el.getAttribute("data-port");
    const targetDomain = el.getAttribute("data-target-domain");
    el.href = resolveServiceUrl(sub, targetDomain, port);
  });

  document.querySelectorAll("[data-subdomain-pill]").forEach((el) => {
    const sub = el.getAttribute("data-subdomain-pill");
    const port = el.getAttribute("data-port");
    const targetDomain = el.getAttribute("data-target-domain");
    const domain =
      currentHost === "localhost" || currentHost === "127.0.0.1"
        ? "localhost"
        : targetDomain || currentHost;
    el.textContent = `${sub}.${domain}`;
    el.href = resolveServiceUrl(sub, targetDomain, port, "subdomain");
  });

  document.querySelectorAll("[data-port-pill]").forEach((el) => {
    const port = el.getAttribute("data-port-pill");
    if (port) {
      el.href = `http://${currentHost}:${port}`;
    }
  });
}

const modeToggleBtn = document.getElementById("linkModeToggle");
if (modeToggleBtn) {
  modeToggleBtn.addEventListener("click", () => {
    const nextIdx = (linkModes.indexOf(linkMode) + 1) % linkModes.length;
    linkMode = linkModes[nextIdx];
    try {
      localStorage.setItem(STORAGE_KEYS.mode, linkMode);
    } catch {
      // Ignore storage failures
    }
    applyLinks();
  });
}
applyLinks();

// Copy URL buttons
document.querySelectorAll("[data-copy-url]").forEach((btn) => {
  btn.addEventListener("click", async () => {
    const card = btn.closest(".card");
    const primaryLink = card ? card.querySelector(".btn-primary") : null;
    const url = primaryLink ? primaryLink.href : window.location.href;
    const orig = btn.textContent;
    try {
      await navigator.clipboard.writeText(url);
      btn.textContent = "Kopiert ✓";
      btn.classList.add("copied");
    } catch {
      btn.textContent = "Fehler";
    }
    setTimeout(() => {
      btn.textContent = orig;
      btn.classList.remove("copied");
    }, 1400);
  });
});

// -----------------------------------------------------------------------------
// Pinning Favorites + Filtering + Search
// -----------------------------------------------------------------------------
let pinnedSet = new Set(loadJson(STORAGE_KEYS.pins, []));
let activeFilter = "all";

const gridEl = document.getElementById("servicesGrid");
const searchInput = document.getElementById("search");
const searchClear = document.getElementById("searchClear");
const emptyState = document.getElementById("emptyState");

function updateCardOrderAndPins() {
  if (!gridEl) return;
  const cards = Array.from(gridEl.querySelectorAll(".card"));
  cards.forEach((card) => {
    const svc = card.getAttribute("data-service");
    const isPinned = pinnedSet.has(svc);
    card.classList.toggle("is-pinned", isPinned);
    const btn = card.querySelector("[data-pin]");
    if (btn) {
      btn.classList.toggle("pinned", isPinned);
      btn.setAttribute("aria-pressed", isPinned ? "true" : "false");
    }
  });

  // Sort pinned cards cleanly to the front while preserving relative service order
  cards
    .sort((a, b) => {
      const pa = pinnedSet.has(a.getAttribute("data-service")) ? 0 : 1;
      const pb = pinnedSet.has(b.getAttribute("data-service")) ? 0 : 1;
      return pa - pb;
    })
    .forEach((card) => gridEl.appendChild(card));

  const pinnedCountEl = document.getElementById("pinnedCount");
  if (pinnedCountEl) {
    pinnedCountEl.textContent = String(pinnedSet.size);
  }
}

function applyFilters() {
  if (!gridEl) return;
  const query = searchInput ? searchInput.value.toLowerCase().trim() : "";
  if (searchClear) {
    searchClear.hidden = query.length === 0;
  }

  let visibleCount = 0;
  gridEl.querySelectorAll(".card").forEach((card) => {
    const svc = card.getAttribute("data-service");
    const group = card.getAttribute("data-group");
    const status = card.getAttribute("data-status");
    const searchText = card.getAttribute("data-search") || "";

    const matchesQuery = query === "" || searchText.includes(query);
    let matchesTab = true;
    if (activeFilter === "pinned") {
      matchesTab = pinnedSet.has(svc);
    } else if (activeFilter === "offline") {
      matchesTab = status === "offline";
    } else if (activeFilter !== "all") {
      matchesTab = group === activeFilter;
    }

    const show = matchesQuery && matchesTab;
    card.style.display = show ? "flex" : "none";
    if (show) visibleCount += 1;
  });

  if (emptyState) {
    emptyState.hidden = visibleCount > 0;
  }
}

document.querySelectorAll("[data-pin]").forEach((btn) => {
  btn.addEventListener("click", () => {
    const svc = btn.getAttribute("data-pin");
    if (!svc) return;
    if (pinnedSet.has(svc)) {
      pinnedSet.delete(svc);
    } else {
      pinnedSet.add(svc);
    }
    saveJson(STORAGE_KEYS.pins, Array.from(pinnedSet));
    updateCardOrderAndPins();
    applyFilters();
  });
});

document.querySelectorAll(".filter-tab").forEach((tab) => {
  tab.addEventListener("click", () => {
    activeFilter = tab.getAttribute("data-filter") || "all";
    document.querySelectorAll(".filter-tab").forEach((t) => {
      t.classList.toggle("active", t === tab);
    });
    applyFilters();
  });
});

if (searchInput) {
  searchInput.addEventListener("input", applyFilters);
  searchInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      const firstVisible = Array.from(document.querySelectorAll(".card")).find(
        (c) => c.style.display !== "none"
      );
      const link = firstVisible ? firstVisible.querySelector(".btn-primary") : null;
      if (link && link.href) {
        window.location.href = link.href;
      }
    } else if (e.key === "Escape") {
      searchInput.value = "";
      searchInput.blur();
      applyFilters();
    }
  });
}

if (searchClear && searchInput) {
  searchClear.addEventListener("click", () => {
    searchInput.value = "";
    searchInput.focus();
    applyFilters();
  });
}

window.addEventListener("keydown", (e) => {
  if (!searchInput) return;
  const tag = document.activeElement ? document.activeElement.tagName : "";
  const inInput = tag === "INPUT" || tag === "TEXTAREA";
  if ((e.key === "/" && !inInput) || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k")) {
    e.preventDefault();
    searchInput.focus();
    searchInput.select();
  } else if (e.key === "Escape" && (inInput || (searchInput.value && searchInput.value.length > 0))) {
    searchInput.value = "";
    searchInput.blur();
    applyFilters();
  }
});

updateCardOrderAndPins();
applyFilters();

// -----------------------------------------------------------------------------
// Live Hardware Telemetry & Service Health Polling
// -----------------------------------------------------------------------------
function setBarLevel(barEl, pct) {
  if (!barEl) return;
  const clamped = Math.max(0, Math.min(100, Number(pct) || 0));
  barEl.style.width = `${clamped}%`;
  barEl.classList.remove("level-warn", "level-crit");
  if (clamped >= 90) {
    barEl.classList.add("level-crit");
  } else if (clamped >= 75) {
    barEl.classList.add("level-warn");
  }
}

async function updateStats() {
  const apiStateEl = document.getElementById("apiState");
  try {
    const res = await fetch("/api/stats", { cache: "no-store" });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const data = await res.json();

    if (apiStateEl) {
      apiStateEl.textContent = "Live";
      apiStateEl.style.color = "var(--ctp-green)";
    }

    // Network rates
    if (data.network) {
      const downEl = document.getElementById("netDown");
      const upEl = document.getElementById("netUp");
      if (downEl) downEl.textContent = data.network.down;
      if (upEl) upEl.textContent = data.network.up;
    }

    // System hardware metrics
    if (data.system) {
      const sys = data.system;
      const cpuPctEl = document.getElementById("cpuPct");
      const cpuTempEl = document.getElementById("cpuTemp");
      const cpuLoadEl = document.getElementById("cpuLoad");
      const memPctEl = document.getElementById("memPct");
      const memValEl = document.getElementById("memVal");
      const uptimeEl = document.getElementById("uptimeVal");

      if (cpuPctEl) cpuPctEl.textContent = `${sys.cpu_pct.toFixed(1)} %`;
      if (cpuTempEl) cpuTempEl.textContent = sys.temp_c !== null && sys.temp_c !== undefined ? `${sys.temp_c.toFixed(1)} °C` : "-- °C";
      if (cpuLoadEl) cpuLoadEl.textContent = `Load ${sys.load_1m.toFixed(2)}`;
      setBarLevel(document.getElementById("cpuBar"), sys.cpu_pct);

      if (memPctEl) memPctEl.textContent = `${sys.mem_pct.toFixed(0)} %`;
      if (memValEl) memValEl.textContent = `${sys.mem_used_gb.toFixed(1)} / ${sys.mem_total_gb.toFixed(1)} GiB`;
      setBarLevel(document.getElementById("memBar"), sys.mem_pct);

      if (uptimeEl) uptimeEl.textContent = formatUptime(sys.uptime_sec);
    }

    // Storage telemetry
    if (Array.isArray(data.storage) && data.storage.length > 0) {
      const primary = data.storage[0];
      const diskPctEl = document.getElementById("diskPct");
      const diskValEl = document.getElementById("diskVal");
      const diskTotalEl = document.getElementById("diskTotal");

      if (diskPctEl) diskPctEl.textContent = `${primary.pct.toFixed(0)} %`;
      if (diskValEl) diskValEl.textContent = `${primary.free_gb.toFixed(0)} GiB frei`;
      if (diskTotalEl) diskTotalEl.textContent = `/ ${primary.total_gb.toFixed(0)} GiB (${primary.path})`;
      setBarLevel(document.getElementById("diskBar"), primary.pct);
    }

    // Service health + latency
    let offlineCount = 0;
    if (data.services) {
      const latencies = data.latencies || {};
      for (const [svc, status] of Object.entries(data.services)) {
        const card = document.querySelector(`.card[data-service="${svc}"]`);
        if (card) card.setAttribute("data-status", status);

        const badge = document.querySelector(`[data-status-for="${svc}"]`);
        if (badge) {
          const dot = badge.querySelector(".status-dot");
          const label = badge.querySelector(".status-label");
          const latEl = badge.querySelector("[data-latency-for]");

          if (status === "online") {
            dot.className = "status-dot status-online";
            label.textContent = "Online";
            label.style.color = "var(--ctp-green)";
            const ms = latencies[svc];
            if (latEl) latEl.textContent = Number.isFinite(ms) ? `${ms} ms` : "";
          } else {
            offlineCount += 1;
            dot.className = "status-dot status-offline";
            label.textContent = "Offline";
            label.style.color = "var(--ctp-red)";
            if (latEl) latEl.textContent = "";
          }
        }
      }
    }

    // Health summary badge & Offline tab counter
    if (data.summary) {
      const sumText = document.getElementById("healthSummaryText");
      const sumDot = document.getElementById("healthSummaryDot");
      if (sumText) sumText.textContent = `${data.summary.online}/${data.summary.total} Online`;
      if (sumDot) {
        sumDot.className = offlineCount === 0 ? "badge-dot dot-green" : "badge-dot dot-warn";
      }
    }

    const offlineTab = document.getElementById("offlineTab");
    const offlineCountEl = document.getElementById("offlineCount");
    if (offlineTab && offlineCountEl) {
      offlineCountEl.textContent = String(offlineCount);
      offlineTab.hidden = offlineCount === 0 && activeFilter !== "offline";
    }

    if (activeFilter === "offline") {
      applyFilters();
    }
  } catch {
    if (apiStateEl) {
      apiStateEl.textContent = "API Offline";
      apiStateEl.style.color = "var(--ctp-red)";
    }
  }
}

let pollTimer = null;
function startPolling() {
  if (pollTimer !== null) return;
  updateStats();
  pollTimer = setInterval(updateStats, 2000);
}

function stopPolling() {
  if (pollTimer !== null) {
    clearInterval(pollTimer);
    pollTimer = null;
  }
}

document.addEventListener("visibilitychange", () => {
  if (document.hidden) {
    stopPolling();
  } else {
    startPolling();
  }
});

startPolling();
