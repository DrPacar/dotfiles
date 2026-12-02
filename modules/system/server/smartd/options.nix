{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  inherit
    (import ../_lib.nix)
    mkNotificationOptions
    mkResourceOptions
    ;
in {
  options.server.smartd = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable S.M.A.R.T. disk/NVMe health daemon with thermal monitoring, smartd-ctl CLI, and push alerts.";
    };

    autodetect = mkOption {
      type = types.bool;
      default = true;
      description = "Automatically detect and monitor all SMART-capable physical disks and NVMe drives.";
    };

    devices = mkOption {
      type = types.listOf (types.attrsOf types.anything);
      default = [];
      description = "Optional explicit smartd device entries merged when custom per-disk rules are needed.";
    };

    tempDiffC = mkOption {
      type = types.ints.positive;
      default = 5;
      description = "Log/alert temperature delta threshold in Celsius (-W diff,info,crit).";
    };

    tempInfoC = mkOption {
      type = types.ints.positive;
      default = 60;
      description = "Informational drive temperature warning threshold in Celsius.";
    };

    tempCriticalC = mkOption {
      type = types.ints.positive;
      default = 70;
      description = "Critical drive temperature alert threshold in Celsius.";
    };

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "smartd.service";
      cpuWeight = 30;
      ioWeight = 30;
      memoryHigh = "48M";
      memoryMax = "96M";
    };

    cli.enable = mkEnableOption "smartd-ctl CLI helper for status, health checks, and NVMe/SMART attributes" // {default = true;};

    notifications = mkNotificationOptions {
      inherit lib config;
      serviceName = "SMART";
    };
  };
}
