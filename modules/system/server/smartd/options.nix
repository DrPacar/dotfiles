{lib, ...}: let
  inherit (lib) mkEnableOption mkOption types;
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

    resources = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enforce systemd cgroup CPU, I/O, and memory limits on smartd.service.";
      };

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 30;
        description = "Systemd CPUWeight for smartd.service.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 30;
        description = "Systemd IOWeight for smartd.service.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = "48M";
        description = "Systemd MemoryHigh threshold for smartd.service.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = "96M";
        description = "Systemd MemoryMax ceiling for smartd.service.";
      };
    };

    cli.enable = mkEnableOption "smartd-ctl CLI helper for status, health checks, and NVMe/SMART attributes" // {default = true;};

    notifications = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Send SMART disk and temperature alerts via server.notify when enabled.";
      };

      handler = mkOption {
        type = types.nullOr (types.either types.str types.package);
        default = null;
        description = "Optional custom notification command accepting '<message>' '<tag>'.";
      };
    };
  };
}
