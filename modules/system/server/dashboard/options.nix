{
  config,
  lib,
  ...
}: let
  inherit (lib) mkOption types;
  inherit (import ../_lib.nix) mkResourceOptions;
in {
  options.server.dashboard = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable centralized landing page dashboard.";
    };

    port = mkOption {
      type = types.port;
      default = config.server.caddy.httpPort or 80;
      description = "HTTP port reflected in dashboard service links (mirrors server.caddy.httpPort by default).";
    };

    apiPort = mkOption {
      type = types.port;
      default = 9095;
      description = "Internal loopback HTTP port for the dashboard telemetry API.";
    };

    addHostsEntries = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to automatically add /etc/hosts entries mapping all local subdomains to 127.0.0.1.";
    };

    storagePaths = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Additional filesystem paths displayed in the dashboard storage telemetry bar ('/' and configured data directories are included automatically and deduplicated by block device).";
    };

    hiddenServices = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["vaultwarden"];
      description = "Optional list of serviceKey names to exclude from dashboard UI cards while keeping reverse-proxy routing active.";
    };

    infraChecks = mkOption {
      type = types.listOf (types.submodule {
        options = {
          key = mkOption {type = types.str;};
          label = mkOption {type = types.str;};
          type = mkOption {type = types.enum ["tcp" "iface"];};
          port = mkOption {
            type = types.nullOr types.port;
            default = null;
          };
          iface = mkOption {
            type = types.nullOr types.str;
            default = null;
          };
          order = mkOption {
            type = types.int;
            default = 500;
          };
        };
      });
      default = [];
      description = "Infrastructure status pills shown in the dashboard header strip.";
    };

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "server-dashboard-api.service";
      cpuWeight = 40;
      ioWeight = 40;
      memoryHigh = "64M";
      memoryMax = "128M";
    };
  };
}
