{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  uCfg = cfg.uptime-kuma;
  uk = import ./_lib.nix {inherit config lib pkgs;};

  syncConfigFile = pkgs.writeText "uptime-kuma-sync-config.json" (builtins.toJSON uk.syncConfig);

  watchdogScript = pkgs.writeShellApplication {
    name = "uptime-kuma-watchdog";
    runtimeInputs = with pkgs; [
      systemd
      curl
      coreutils
    ];
    runtimeEnv =
      uk.commonEnv
      // {
        FAILURE_THRESHOLD = toString uCfg.watchdog.failureThreshold;
        NOTIFY_BIN = uk.notifyBin;
      };
    text = builtins.readFile ./scripts/watchdog.sh;
  };
in {
  config = mkIf (cfg.enable && uCfg.enable) {
    sops.secrets.ntfy_publish_token = mkIf (uCfg.notifications.ntfy.enable && (cfg.notify.enable or false) && (cfg.notify.auth.enable or false)) {
      restartUnits = ["uptime-kuma-sync.service"];
    };

    services.uptime-kuma = {
      enable = true;
      settings =
        {
          PORT = toString uCfg.port;
          HOST = "127.0.0.1";
        }
        // lib.optionalAttrs uCfg.resources.enable {
          NODE_OPTIONS = "--max-old-space-size=${toString uCfg.resources.nodeMaxOldSpaceMb}";
        };
    };

    systemd.services = lib.mkMerge [
      (mkIf uCfg.resources.enable {
        uptime-kuma.serviceConfig = {
          CPUWeight = uCfg.resources.cpuWeight;
          IOWeight = uCfg.resources.ioWeight;
          MemoryHigh = uCfg.resources.memoryHigh;
          MemoryMax = uCfg.resources.memoryMax;
        };
      })
      (mkIf uCfg.sync.enable {
        uptime-kuma-sync = {
          description = "Synchronize declarative configuration into Uptime Kuma";
          after = ["uptime-kuma.service"];
          wants = ["uptime-kuma.service"];
          wantedBy = ["multi-user.target"];
          restartTriggers = [syncConfigFile ./scripts/sync.py];

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.python3}/bin/python3 ${./scripts/sync.py} --db ${uk.dbPath} --config ${syncConfigFile}";
          };
        };
      })
      (mkIf uCfg.watchdog.enable {
        uptime-kuma-watchdog = {
          description = "Health check and auto-recovery for Uptime Kuma";
          serviceConfig = {
            Type = "oneshot";
            RuntimeDirectory = "uptime-kuma-watchdog";
            RuntimeDirectoryPreserve = "yes";
            ExecStart = "${watchdogScript}/bin/uptime-kuma-watchdog";
          };
        };
      })
    ];

    systemd.timers.uptime-kuma-watchdog = mkIf uCfg.watchdog.enable {
      description = "Timer for Uptime Kuma health check";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "2m";
        OnUnitActiveSec = uCfg.watchdog.interval;
        RandomizedDelaySec = "10s";
      };
    };
  };
}
