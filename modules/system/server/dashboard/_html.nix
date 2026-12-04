{
  pkgs,
  lib,
  config,
  hostName,
  servicesList,
}: let
  serverCfg = config.server;
  dCfg = serverCfg.dashboard;

  displayTitle =
    if serverCfg.domain != null
    then serverCfg.domain
    else hostName;

  groupForCategory = cat:
    if builtins.elem cat ["Monitoring & Status" "Netzwerk & Sicherheit" "Sicherheit & Passwörter"]
    then "System & Sicherheit"
    else if builtins.elem cat ["Fotos & Medien" "Dokumente & Archiv"]
    then "Cloud & Daten"
    else "Medien & Arr";

  hidden = dCfg.hiddenServices or [];
  visibleServices = builtins.filter (s: !(builtins.elem s.serviceKey hidden)) servicesList;
  countGroup = grp: builtins.length (builtins.filter (s: (groupForCategory s.category) == grp) visibleServices);
  # `or` only covers missing attributes; domains are nullable options
  orEmpty = v:
    if v == null
    then ""
    else v;
  baseDomain = orEmpty (serverCfg.domain or null);
  shortSubLabel = s: let
    dom = orEmpty (s.domain or null);
  in
    if baseDomain != "" && dom == baseDomain
    then s.subdomain
    else if baseDomain != "" && lib.hasSuffix ".${baseDomain}" dom
    then "${s.subdomain}.${lib.removeSuffix ".${baseDomain}" dom}"
    else if dom != ""
    then "${s.subdomain}.${dom}"
    else s.subdomain;

  indexHtml = pkgs.writeTextDir "index.html" ''
    <!DOCTYPE html>
    <html lang="de">
    <head>
      <meta charset="UTF-8">
      <meta name="viewport" content="width=device-width, initial-scale=1.0">
      <title>${displayTitle} &bull; Dashboard</title>
      <link rel="icon" type="image/svg+xml" href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='%23cba6f7'><path d='M12 2L2 7l10 5 10-5-10-5zM2 17l10 5 10-5M2 12l10 5 10-5'/></svg>">
      <link rel="stylesheet" href="style.css">
    </head>
    <body data-base-domain="${baseDomain}">
      <div class="container">
        <header>
          <div class="brand">
            <h1>
              <svg width="32" height="32" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2">
                <path d="M12 2L2 7l10 5 10-5-10-5zM2 17l10 5 10-5M2 12l10 5 10-5"/>
              </svg>
              ${displayTitle}
            </h1>
            <p>${
      if serverCfg.domain != null
      then "Homelab Control Center &bull; ${hostName}"
      else "Server Dashboard &bull; ${hostName}"
    }</p>
          </div>
          <div class="header-meta">
            <div class="badge" id="healthSummaryBadge" title="Gesamtstatus aller aktiven Web-Dienste">
              <span class="badge-dot" id="healthSummaryDot"></span>
              <span id="healthSummaryText">${toString (builtins.length visibleServices)} Dienste</span>
            </div>
            <div class="infra-strip" id="infraStrip" aria-label="Infrastruktur-Status"></div>
            <div class="badge" title="Server-Uptime">
              <span class="muted">Uptime</span>
              <span id="uptimeVal" class="mono">--</span>
            </div>
            <div class="clock" id="clock">00:00:00</div>
          </div>
        </header>

        <section class="telemetry-grid" aria-label="System-Telemetrie">
          <div class="telemetry-card">
            <div class="telemetry-head">
              <span class="telemetry-label">CPU &amp; Last</span>
              <span class="telemetry-meta mono" id="cpuTemp">-- °C</span>
            </div>
            <div class="telemetry-value-row">
              <span class="telemetry-value mono" id="cpuPct">-- %</span>
              <span class="telemetry-sub mono" id="cpuLoad">Load --</span>
            </div>
            <svg class="sparkline" viewBox="0 0 120 22" preserveAspectRatio="none" aria-hidden="true">
              <polyline id="cpuSpark" fill="none" stroke="var(--ctp-blue)" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" points=""/>
            </svg>
            <div class="progress-track"><div class="progress-fill" id="cpuBar" style="width: 0%"></div></div>
          </div>

          <div class="telemetry-card">
            <div class="telemetry-head">
              <span class="telemetry-label">Arbeitsspeicher</span>
              <span class="telemetry-meta mono" id="memPct">-- %</span>
            </div>
            <div class="telemetry-value-row">
              <span class="telemetry-value mono" id="memVal">-- / -- GiB</span>
            </div>
            <div class="telemetry-spacer"></div>
            <div class="progress-track"><div class="progress-fill" id="memBar" style="width: 0%"></div></div>
          </div>

          <div class="telemetry-card" id="diskCard">
            <div class="telemetry-head">
              <span class="telemetry-label">Speicher</span>
              <span class="telemetry-meta mono" id="diskPct">-- %</span>
            </div>
            <div class="telemetry-value-row">
              <span class="telemetry-value mono" id="diskVal">-- frei</span>
              <span class="telemetry-sub mono" id="diskTotal">/ -- GiB</span>
            </div>
            <div class="telemetry-spacer"></div>
            <div class="progress-track"><div class="progress-fill" id="diskBar" style="width: 0%"></div></div>
          </div>

          <div class="telemetry-card">
            <div class="telemetry-head">
              <span class="telemetry-label">Netzwerk (Live)</span>
              <span class="telemetry-meta mono" id="apiState">Verbunden</span>
            </div>
            <div class="net-values mono">
              <span class="net-down">↓ <strong id="netDown">--</strong></span>
              <span class="net-up">↑ <strong id="netUp">--</strong></span>
            </div>
            <svg class="sparkline" viewBox="0 0 120 22" preserveAspectRatio="none" aria-hidden="true">
              <polyline id="netDownSpark" fill="none" stroke="var(--ctp-green)" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" points=""/>
              <polyline id="netUpSpark" fill="none" stroke="var(--ctp-blue)" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" stroke-opacity="0.75" points=""/>
            </svg>
          </div>
        </section>

        <section class="controls-bar">
          <div class="search-container">
            <input type="text" class="search-input" id="search" placeholder="Dienst suchen... ('/' oder Strg+K &bull; Enter öffnet ersten Treffer)">
            <button type="button" class="search-clear" id="searchClear" title="Suche leeren (Esc)" hidden>&times;</button>
          </div>
          <div class="controls-actions">
            <button type="button" class="mode-toggle" id="linkModeToggle" title="Zwischen Subdomain-Routing und Direkt-Port-Links umschalten">
              Links: <strong id="linkModeLabel">Auto</strong>
            </button>
            <button type="button" class="mode-toggle" id="viewModeToggle" title="Zwischen Standard- und Kompaktansicht umschalten">
              Ansicht: <strong id="viewModeLabel">Standard</strong>
            </button>
          </div>
        </section>

        <nav class="filter-tabs" id="filterTabs" aria-label="Kategorien">
          <button type="button" class="filter-tab active" data-filter="all">Alle <span class="tab-count">${toString (builtins.length visibleServices)}</span></button>
          <button type="button" class="filter-tab" data-filter="pinned">Favoriten <span class="tab-count" id="pinnedCount">0</span></button>
          <button type="button" class="filter-tab" data-filter="Cloud & Daten">Cloud &amp; Daten <span class="tab-count">${toString (countGroup "Cloud & Daten")}</span></button>
          <button type="button" class="filter-tab" data-filter="System & Sicherheit">System &amp; Sicherheit <span class="tab-count">${toString (countGroup "System & Sicherheit")}</span></button>
          <button type="button" class="filter-tab" data-filter="Medien & Arr">Medien &amp; Arr <span class="tab-count">${toString (countGroup "Medien & Arr")}</span></button>
          <button type="button" class="filter-tab" data-filter="offline" id="offlineTab" hidden>Offline <span class="tab-count tab-count-alert" id="offlineCount">0</span></button>
        </nav>

        <div class="grid" id="servicesGrid">
          ${lib.concatMapStringsSep "\n" (s: let
        group = groupForCategory s.category;
      in ''
        <article class="card" style="--card-color: ${s.color};" data-service="${s.serviceKey}" data-group="${group}" data-status="unknown" data-search="${lib.toLower s.name} ${lib.toLower s.category} ${lib.toLower group} ${lib.toLower s.desc} ${lib.toLower s.subdomain}">
          <div>
            <div class="card-header">
              <div class="card-icon">
                ${s.icon}
              </div>
              <div class="card-header-right">
                <div class="card-status-badge" data-status-for="${s.serviceKey}">
                  <span class="status-dot status-loading"></span>
                  <span class="status-label">Prüfe...</span>
                  <span class="status-latency mono" data-latency-for="${s.serviceKey}"></span>
                </div>
                <button type="button" class="pin-btn" data-pin="${s.serviceKey}" title="Als Favorit anpinnen" aria-label="${s.name} anpinnen">&#9733;</button>
              </div>
            </div>
            <div class="card-body">
              <div class="card-category">${s.category}</div>
              <h3><a href="http://${s.subdomain}.${hostName}" class="card-title-link" data-subdomain="${s.subdomain}" data-target-domain="${orEmpty (s.domain or null)}" data-port="${toString s.port}">${s.name}</a></h3>
              <p class="card-desc">${s.desc}</p>
            </div>
          </div>
          <div class="card-actions">
            <a href="http://${s.subdomain}.${hostName}" class="btn-primary" data-subdomain="${s.subdomain}" data-target-domain="${orEmpty (s.domain or null)}" data-port="${toString s.port}">
              Öffnen &rarr;
            </a>
            <div class="links-row">
              <a href="http://${s.subdomain}.${hostName}" class="pill-link" data-subdomain-pill="${s.subdomain}" data-target-domain="${orEmpty (s.domain or null)}" data-port="${toString s.port}" title="Subdomain aufrufen">
                ${shortSubLabel s}
              </a>
              <button type="button" class="pill-copy" data-copy-url="${s.subdomain}" title="URL in Zwischenablage kopieren" aria-label="URL kopieren">Kopieren</button>
              <a href="http://${hostName}:${toString s.port}" class="pill-info" data-port-pill="${toString s.port}" title="Direkt über Port aufrufen">
                :${toString s.port}
              </a>
            </div>
          </div>
        </article>
      '')
      visibleServices}
        </div>

        <div class="empty-state" id="emptyState" hidden>
          Keine passenden Dienste gefunden. Drücke <kbd>Esc</kbd>, um den Filter zurückzusetzen.
        </div>

        <footer>
          <p>${displayTitle} &bull; Shortcuts: <kbd>/</kbd> oder <kbd>Strg+K</kbd> Suchen &middot; <kbd>Enter</kbd> Öffnen &middot; <kbd>Esc</kbd> Reset</p>
        </footer>
      </div>

      <script src="app.js"></script>
    </body>
    </html>
  '';
in
  pkgs.symlinkJoin {
    name = "server-dashboard-web";
    paths = [
      indexHtml
      ./_web
    ];
  }
