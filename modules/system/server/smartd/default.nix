{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  sCfg = cfg.smartd;
  sd = import ./_lib.nix {inherit config lib pkgs;};

  smartdFlags = "-a -o on -S on -W ${toString sCfg.tempDiffC},${toString sCfg.tempInfoC},${toString sCfg.tempCriticalC}";

  notifyHookScript = pkgs.writeShellApplication {
    name = "smartd-notify-hook";
    runtimeInputs = with pkgs; [coreutils];
    runtimeEnv = {
      NOTIFY_BIN = sd.notifyBin;
    };
    text = builtins.readFile ./scripts/notify-hook.sh;
  };
in {
  config = mkIf (cfg.enable && sCfg.enable) {
    assertions = [
      {
        assertion = sCfg.tempCriticalC > sCfg.tempInfoC;
        message = "server.smartd: 'tempCriticalC' must be greater than 'tempInfoC'.";
      }
      {
        assertion = sCfg.autodetect || sCfg.devices != [];
        message = "server.smartd: either 'autodetect = true' or explicit 'devices' must be configured.";
      }
    ];

    services.smartd = {
      enable = true;
      autodetect = sCfg.autodetect;
      devices = mkIf (sCfg.devices != []) sCfg.devices;
      defaults = {
        autodetected = smartdFlags;
        monitored = smartdFlags;
      };
      notifications = {
        wall.enable = false;
        mail = mkIf sCfg.notifications.enable {
          enable = true;
          recipient = "smartd@localhost";
          mailer = "${notifyHookScript}/bin/smartd-notify-hook";
        };
      };
    };

    systemd.services.smartd.serviceConfig = mkIf sCfg.resources.enable {
      CPUWeight = sCfg.resources.cpuWeight;
      IOWeight = sCfg.resources.ioWeight;
      MemoryHigh = sCfg.resources.memoryHigh;
      MemoryMax = sCfg.resources.memoryMax;
    };
  };
}
