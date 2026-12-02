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
  inherit (import ../_lib.nix) mkResourceServiceConfig mkWatchdogUnit;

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
  watchdogUnit = mkWatchdogUnit {
    inherit lib;
    name = "uptime-kuma-watchdog";
    description = "Health check and auto-recovery for Uptime Kuma";
    timerDescription = "Timer for Uptime Kuma health check";
    script = watchdogScript;
    interval = uCfg.watchdog.interval;
  };
in {
  config = mkIf (cfg.enable && uCfg.enable) {
    sops.secrets.ntfy_publish_token = mkIf (uCfg.notifications.ntfy.enable && (cfg.notify.enable or false) && (cfg.notify.auth.enable or false) && (cfg.notify.auth.manageSecret or true)) {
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
      {
        uptime-kuma.serviceConfig = mkResourceServiceConfig lib uCfg.resources;
      }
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
        uptime-kuma-watchdog = watchdogUnit.service;
      })
    ];

    systemd.timers.uptime-kuma-watchdog = mkIf uCfg.watchdog.enable watchdogUnit.timer;
  };
}
