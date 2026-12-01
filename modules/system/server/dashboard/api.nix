{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf optional optionals;
  cfg = config.server;
  dCfg = cfg.dashboard;
  arrCfg = cfg.arr or {};
  arrEnabled = arrCfg.enable or false;

  servicesList = import ./_services.nix {inherit lib config;};
  hidden = dCfg.hiddenServices or [];
  visibleServices = builtins.filter (s: !(builtins.elem s.serviceKey hidden)) servicesList;

  servicePortsJson = builtins.toJSON (
    lib.listToAttrs (map (s: {
        name = s.serviceKey;
        value = s.port;
      })
      visibleServices)
  );

  candidateStoragePaths = lib.unique (
    ["/"]
    ++ optionals arrEnabled [arrCfg.dataDir]
    ++ optionals (cfg.immich.enable or false) [(toString cfg.immich.mediaLocation)]
    ++ dCfg.storagePaths
  );

  storagePathsJson = builtins.toJSON candidateStoragePaths;

  infraChecks =
    optional (cfg.postgresql.enable or false) {
      key = "postgresql";
      label = "PostgreSQL";
      type = "tcp";
      port = cfg.postgresql.port;
    }
    ++ optional (cfg.samba.enable or false) {
      key = "samba";
      label = "Samba SMB";
      type = "tcp";
      port = 445;
    }
    ++ optional (cfg.tailscale.enable or false) {
      key = "tailscale";
      label = "Tailscale";
      type = "iface";
      iface = config.services.tailscale.interfaceName;
    }
    ++ optional (config.networking.systemVPN.enable or false) {
      key = "system-vpn";
      label = "System-VPN";
      type = "iface";
      iface = config.networking.systemVPN.interfaceName;
    }
    ++ optional (arrEnabled && (arrCfg.vpn.enable or false)) {
      key = "arr-vpn";
      label = "ProtonVPN (Arr)";
      type = "iface";
      iface = "${arrCfg.vpn.namespace}-br";
    };

  infraJson = builtins.toJSON infraChecks;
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
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
        }
        // lib.optionalAttrs dCfg.resources.enable {
          CPUWeight = dCfg.resources.cpuWeight;
          IOWeight = dCfg.resources.ioWeight;
          MemoryHigh = dCfg.resources.memoryHigh;
          MemoryMax = dCfg.resources.memoryMax;
        };
    };
  };
}
