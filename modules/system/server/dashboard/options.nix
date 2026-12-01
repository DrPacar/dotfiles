{lib, ...}: let
  inherit (lib) mkEnableOption mkOption types;
in {
  options.server.dashboard = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable centralized landing page dashboard.";
    };

    port = mkOption {
      type = types.port;
      default = 80;
      description = "HTTP port on which Caddy listens for the dashboard.";
    };

    apiPort = mkOption {
      type = types.port;
      default = 9095;
      description = "Internal loopback HTTP port for the dashboard telemetry API.";
    };

    addHostsEntries = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to automatically add /etc/hosts entries mapping all subdomains to 127.0.0.1.";
    };

    storagePaths = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Additional filesystem paths displayed in the dashboard storage telemetry bar ('/' and configured data directories are included automatically and deduplicated by block device).";
    };

    hiddenServices = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["flaresolverr"];
      description = "Optional list of serviceKey names to exclude from dashboard UI cards while keeping reverse-proxy routing active.";
    };

    resources = {
      enable = mkEnableOption "systemd cgroup limits for server-dashboard-api" // {default = true;};

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 40;
        description = "Systemd CPUWeight for server-dashboard-api.service.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 40;
        description = "Systemd IOWeight for server-dashboard-api.service.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = "64M";
        description = "Systemd MemoryHigh threshold for server-dashboard-api.service.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = "128M";
        description = "Systemd MemoryMax ceiling for server-dashboard-api.service.";
      };
    };
  };
}
