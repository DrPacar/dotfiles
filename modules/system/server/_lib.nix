# Shared helper builders across server modules (notifications, resource limits, supervision, hardening, URLs).
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  mkNotifyBin = {
    pkgs,
    lib,
    config,
    enable,
    handler,
    name,
    title,
    topic ? null,
  }: let
    notifyCfg = config.server.notify or {};
    targetTopic =
      if topic != null
      then topic
      else (notifyCfg.alertTopic or "alerts");
    tokenFile =
      if (notifyCfg.auth.enable or false)
      then (notifyCfg.auth.publishTokenFile or null)
      else null;
  in
    if !enable
    then ""
    else if handler != null
    then
      if builtins.isString handler
      then let
        customHandler = pkgs.writeShellApplication {
          inherit name;
          text = ''
            export PATH="''${PATH:+$PATH:}/run/current-system/sw/bin"
            ${handler}
          '';
        };
      in "${customHandler}/bin/${name}"
      else lib.getExe handler
    else if (notifyCfg.enable or false)
    then let
      defaultHandler = pkgs.writeShellApplication {
        inherit name;
        runtimeInputs = [
          pkgs.curl
          pkgs.coreutils
        ];
        text = ''
          MSG="''${1:-${title} notification}"
          TAG="''${2:-warning}"
          PRIORITY="default"
          case "$TAG" in
            *rotating_light* | *warning* | *fire* | *skull* | *sos* | *exclamation* | *red_circle* | *no_entry* | *alert* | *bangbang* | *boom* | x)
              PRIORITY="high"
              ;;
          esac
          AUTH_ARGS=()
          ${lib.optionalString (tokenFile != null) ''
            if [ -r "${toString tokenFile}" ]; then
              TOKEN="$(tr -d '\r\n' < "${toString tokenFile}")"
              if [ -n "$TOKEN" ]; then
                AUTH_ARGS=(-H "Authorization: Bearer $TOKEN")
              fi
            fi
          ''}
          curl -fsS -m 5 \
            "''${AUTH_ARGS[@]}" \
            -H "Title: ${title}" \
            -H "Tags: $TAG" \
            -H "Priority: $PRIORITY" \
            -d "$MSG" \
            "http://127.0.0.1:${toString (notifyCfg.port or 2586)}/${targetTopic}" >/dev/null
        '';
      };
    in "${defaultHandler}/bin/${name}"
    else "";

  mkResourceOptions = {
    lib,
    serviceName,
    cpuWeight ? 50,
    ioWeight ? 50,
    memoryHigh,
    memoryMax,
    extraOptions ? {},
  }: let
    inherit (lib) mkOption types;
  in
    {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enforce systemd cgroup CPU, I/O, and memory guardrails on ${serviceName}.";
      };

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = cpuWeight;
        description = "Systemd CPUWeight for ${serviceName}.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = ioWeight;
        description = "Systemd IOWeight for ${serviceName}.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = memoryHigh;
        description = "Systemd MemoryHigh throttle threshold for ${serviceName}.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = memoryMax;
        description = "Systemd MemoryMax hard ceiling for ${serviceName}.";
      };
    }
    // extraOptions;

  mkResourceServiceConfig = lib: resCfg:
    lib.mkIf resCfg.enable {
      CPUWeight = resCfg.cpuWeight;
      IOWeight = resCfg.ioWeight;
      MemoryHigh = resCfg.memoryHigh;
      MemoryMax = resCfg.memoryMax;
    };

  mkNotificationOptions = {
    lib,
    config,
    serviceName,
    defaultEnable ? (config.server.notify.enable or false),
    handlerExample ? "ntfy-send alerts \"${serviceName}: $1\"",
  }: let
    inherit (lib) mkOption types;
  in {
    enable = mkOption {
      type = types.bool;
      default = defaultEnable;
      description = "Send alerts via local notification handler when ${serviceName} degrades or restarts.";
    };

    handler = mkOption {
      type = types.nullOr (types.either types.str types.package);
      default = null;
      example = handlerExample;
      description = "Optional custom notification handler script ($1 = message, $2 = ntfy tag). Defaults to server.notify when null.";
    };
  };

  # Per-service liveness supervision knobs consumed by server-supervisor via
  # server.services.<name>.health (see supervisor/default.nix).
  mkWatchdogOptions = {
    lib,
    serviceName,
    failureThreshold ? 3,
    startGraceSec ? 120,
    extraOptions ? {},
  }: let
    inherit (lib) mkEnableOption mkOption types;
  in
    {
      enable = mkEnableOption "liveness supervision of ${serviceName} (probe-triggered restarts and failed-unit revival)" // {default = true;};

      failureThreshold = mkOption {
        type = types.ints.positive;
        default = failureThreshold;
        description = "Consecutive failed supervision passes before the service is restarted.";
      };

      startGraceSec = mkOption {
        type = types.ints.unsigned;
        default = startGraceSec;
        description = "Seconds after (re)start during which probe failures of ${serviceName} are ignored.";
      };
    }
    // extraOptions;

  # Baseline systemd sandbox for the stack's own helper units (sync/setup oneshots,
  # APIs, supervisors). Everything is read-only except `writablePaths`; network access
  # is limited to loopback-capable inet sockets unless disabled.
  #   capabilities = null keeps the bounding set untouched (use for root units whose
  #   needs are not fully known); a list restricts it (empty list drops everything).
  mkHardenedServiceConfig = {
    lib,
    writablePaths ? [],
    readOnlyPaths ? [],
    network ? true,
    netlink ? false,
    capabilities ? null,
    privateDevices ? true,
    protectHome ? true,
    memoryDenyWriteExecute ? true,
    restrictNamespaces ? true,
    protectSystem ? "strict",
    syscallFilter ? ["@system-service"],
  }:
    {
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = privateDevices;
      ProtectSystem = protectSystem;
      ProtectHome = protectHome;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictSUIDSGID = true;
      RestrictRealtime = true;
      RestrictNamespaces = restrictNamespaces;
      LockPersonality = true;
      MemoryDenyWriteExecute = memoryDenyWriteExecute;
      SystemCallArchitectures = "native";
      SystemCallFilter = syscallFilter;
      SystemCallErrorNumber = "EPERM";
      RestrictAddressFamilies =
        ["AF_UNIX"]
        ++ lib.optionals network ["AF_INET" "AF_INET6"]
        ++ lib.optional netlink "AF_NETLINK";
    }
    // lib.optionalAttrs (writablePaths != []) {ReadWritePaths = writablePaths;}
    // lib.optionalAttrs (readOnlyPaths != []) {ReadOnlyPaths = readOnlyPaths;}
    // lib.optionalAttrs (capabilities != null) {
      CapabilityBoundingSet =
        if capabilities == []
        then [""]
        else capabilities;
      AmbientCapabilities = [""];
    };

  mkExternalUrl = {
    config,
    subdomain,
    port,
  }: let
    cfg = config.server;
    hostName = config.networking.hostName;
    tsEnabled = cfg.tailscale.enable or false;
  in
    if cfg.domain != null
    then "https://${subdomain}.${cfg.domain}"
    else if tsEnabled && cfg.tailscaleDomain != null
    then "http://${subdomain}.${hostName}.${cfg.tailscaleDomain}"
    else "http://127.0.0.1:${toString port}";

  # Registry helpers backed by options.server.services
  getProxyServices = {
    lib,
    config,
  }: let
    services = builtins.attrValues (config.server.services or {});
    eligible = builtins.filter (s: s.enable && s.proxy.enable && s.port != null && s.subdomain != null) services;
  in
    lib.sort (
      a: b:
        if a.dashboard.order != b.dashboard.order
        then a.dashboard.order < b.dashboard.order
        else a.serviceKey < b.serviceKey
    )
    eligible;

  getDashboardServices = {
    lib,
    config,
  }: let
    services = builtins.attrValues (config.server.services or {});
    eligible = builtins.filter (s: s.enable && s.dashboard.enable && s.port != null && s.subdomain != null) services;
    sorted =
      lib.sort (
        a: b:
          if a.dashboard.order != b.dashboard.order
          then a.dashboard.order < b.dashboard.order
          else a.serviceKey < b.serviceKey
      )
      eligible;
  in
    map (s: {
      inherit (s) name serviceKey subdomain aliases domain port;
      inherit (s.dashboard) category desc color icon;
    })
    sorted;

  getServiceMonitors = {
    lib,
    config,
  }: let
    services = builtins.attrValues (config.server.services or {});
    activeServices = builtins.filter (s: s.enable) services;
    rawMonitors =
      lib.concatMap (
        svc:
          map (m: m // {inherit svc;}) (builtins.filter (m: m.enable) svc.monitors)
      )
      activeServices;
    sorted =
      lib.sort (
        a: b:
          if a.order != b.order
          then a.order < b.order
          else a.name < b.name
      )
      rawMonitors;
    toKumaMonitor = m:
      if m.type == "http"
      then {
        inherit (m) name type interval group;
        url =
          if m.url != null
          then m.url
          else "http://127.0.0.1:${toString m.svc.port}${m.path}";
        retry_interval = m.retryInterval;
        maxretries = m.maxRetries;
      }
      else if m.type == "port"
      then {
        inherit (m) name type hostname interval group;
        port =
          if m.port != null
          then m.port
          else m.svc.port;
        retry_interval = m.retryInterval;
        maxretries = m.maxRetries;
      }
      else if m.type == "dns"
      then {
        inherit (m) name type hostname interval group;
        dns_resolve_server = m.dnsResolveServer;
        dns_resolve_type = m.dnsResolveType;
        retry_interval = m.retryInterval;
        maxretries = m.maxRetries;
      }
      else {
        inherit (m) name type hostname interval group;
        retry_interval = m.retryInterval;
        maxretries = m.maxRetries;
      };
  in
    map toKumaMonitor sorted;
}
