{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf optionals;
  cfg = config.server;
  dCfg = cfg.dashboard;
  arrCfg = cfg.arr or {};

  servicesList = import ./_services.nix {inherit lib config;};

  servicePortsJson = builtins.toJSON (
    lib.listToAttrs (map (s: {
        name = s.serviceKey;
        value = s.port;
      })
      servicesList)
  );

  candidateStoragePaths = lib.unique (
    ["/"]
    ++ optionals (arrCfg.enable or false) [arrCfg.dataDir]
    ++ optionals (cfg.immich.enable or false) [(toString cfg.immich.mediaLocation)]
    ++ dCfg.storagePaths
  );

  storagePathsJson = builtins.toJSON candidateStoragePaths;
in {
  config = mkIf (cfg.enable && dCfg.enable) {
    systemd.services.server-dashboard-api = {
      description = "Server Dashboard Real-time Telemetry & Health API";
      wantedBy = ["multi-user.target"];
      after = ["network.target"];
      serviceConfig =
        {
          DynamicUser = true;
          ExecStart = "${pkgs.python3}/bin/python3 ${./api.py} --port ${toString dCfg.apiPort} --services '${servicePortsJson}' --paths '${storagePathsJson}'";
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
