{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (import ../_lib.nix) getDashboardServices mkHardenedServiceConfig;
  cfg = config.server;
  dCfg = cfg.dashboard;

  servicesList = getDashboardServices {inherit lib config;};
  hidden = dCfg.hiddenServices or [];
  visibleServices = builtins.filter (s: !(builtins.elem s.serviceKey hidden)) servicesList;

  servicePortsJson = builtins.toJSON (
    lib.listToAttrs (map (s: {
        name = s.serviceKey;
        value = s.port;
      })
      visibleServices)
  );

  candidateStoragePaths = lib.unique (["/"] ++ (cfg.storagePaths or []) ++ dCfg.storagePaths);
  storagePathsJson = builtins.toJSON candidateStoragePaths;

  externalInfraChecks = lib.optional (config.networking.systemVPN.enable or false) {
    key = "system-vpn";
    label = "System-VPN";
    type = "iface";
    port = null;
    iface = config.networking.systemVPN.interfaceName;
    order = 40;
  };

  sortedInfraChecks =
    lib.sort (
      a: b:
        if a.order != b.order
        then a.order < b.order
        else a.key < b.key
    )
    ((cfg.infraChecks or []) ++ dCfg.infraChecks ++ externalInfraChecks);

  toInfraJsonItem = c:
    {
      inherit (c) key label type;
    }
    // lib.optionalAttrs (c.port != null) {inherit (c) port;}
    // lib.optionalAttrs (c.iface != null) {inherit (c) iface;};

  infraJson = builtins.toJSON (map toInfraJsonItem sortedInfraChecks);

  dashboardCheckScript = pkgs.writeShellApplication {
    name = "dashboard-check";
    runtimeInputs = with pkgs; [
      systemd
      curl
      gnugrep
    ];
    text = ''
      systemctl is-active --quiet server-dashboard-api.service || exit 1
      body=$(curl -fsS -m 5 "http://127.0.0.1:${toString dCfg.apiPort}/api/stats" || true)
      printf '%s' "$body" | grep -q '"system"' || exit 1
      echo "[PASS] Dashboard telemetry API healthy (port ${toString dCfg.apiPort})"
    '';
  };
in {
  config = mkIf (cfg.enable && dCfg.enable) {
    systemd.services.server-dashboard-api = {
      description = "Server Dashboard Real-time Telemetry & Health API";
      wantedBy = ["multi-user.target"];
      after = ["network.target"];
      serviceConfig =
        {
          DynamicUser = true;
          ExecStart = "${pkgs.python3}/bin/python3 ${./api.py} --port ${toString dCfg.apiPort} --services '${servicePortsJson}' --paths '${storagePathsJson}' --infra '${infraJson}'";
          Restart = "always";
          RestartSec = 3;
          UMask = "0077";
        }
        // mkHardenedServiceConfig {
          inherit lib;
          capabilities = [];
        }
        // lib.optionalAttrs dCfg.resources.enable {
          CPUWeight = dCfg.resources.cpuWeight;
          IOWeight = dCfg.resources.ioWeight;
          MemoryHigh = dCfg.resources.memoryHigh;
          MemoryMax = dCfg.resources.memoryMax;
        };
    };

    server.services.dashboard-api = {
      name = "Server Dashboard API";
      port = dCfg.apiPort;
      health = {
        units = ["server-dashboard-api.service"];
        probes = [
          {
            name = "Telemetry API";
            url = "http://127.0.0.1:${toString dCfg.apiPort}/api/stats";
            expectBody = "\"system\"";
          }
        ];
      };
    };

    server.checks.dashboard = {
      enable = true;
      order = 145;
      label = "dashboard check";
      command = ["${lib.getExe dashboardCheckScript}"];
    };
  };
}
