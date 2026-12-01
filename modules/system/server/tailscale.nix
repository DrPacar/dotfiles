{
  config,
  lib,
  ...
}: let
  inherit (lib) boolToString mkIf mkOption types;
  cfg = config.server;
  tsCfg = cfg.tailscale;
in {
  options.server.tailscale = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Tailscale daemon tuned for headless server operation.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = true;
      description = "Open the Tailscale UDP port (41641) in the firewall for direct P2P hole-punching.";
    };

    trustedInterface = mkOption {
      type = types.bool;
      default = true;
      description = "Add the Tailscale interface to trustedInterfaces so internal services are accessible over Tailnet.";
    };

    acceptDns = mkOption {
      type = types.bool;
      default = false;
      description = "Whether the server should accept Tailnet DNS overrides. Disabled by default so the server does not override its own AdGuard/WireGuard resolver setup.";
    };

    acceptRoutes = mkOption {
      type = types.bool;
      default = false;
      description = "Whether the server should accept subnet routes advertised by other Tailscale nodes.";
    };

    disableTaildrop = mkOption {
      type = types.bool;
      default = true;
      description = "Disable Taildrop file reception on headless servers.";
    };

    extraSetFlags = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Additional flags passed to 'tailscale set'.";
    };

    resources = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enforce systemd cgroup CPU, I/O, and memory guardrails on tailscaled.service.";
      };

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 80;
        description = "Systemd CPUWeight for tailscaled.service.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 80;
        description = "Systemd IOWeight for tailscaled.service.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = "128M";
        description = "Systemd MemoryHigh throttle threshold for tailscaled.service.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = "256M";
        description = "Systemd MemoryMax hard ceiling for tailscaled.service.";
      };
    };
  };

  config = mkIf (cfg.enable && tsCfg.enable) {
    services.tailscale = {
      enable = true;
      openFirewall = tsCfg.openFirewall;
      disableTaildrop = tsCfg.disableTaildrop;

      # Explicitly not a subnet router or exit node (keeps IP forwarding disabled),
      # while keeping loose reverse-path filtering compatible with multi-homed VPN/LAN links.
      useRoutingFeatures = "client";

      extraSetFlags =
        [
          "--operator=${cfg.adminUser}"
          "--accept-dns=${boolToString tsCfg.acceptDns}"
          "--accept-routes=${boolToString tsCfg.acceptRoutes}"
          "--advertise-exit-node=false"
          "--advertise-routes="
        ]
        ++ tsCfg.extraSetFlags;
    };

    systemd.services.tailscaled.serviceConfig = mkIf tsCfg.resources.enable {
      CPUWeight = tsCfg.resources.cpuWeight;
      IOWeight = tsCfg.resources.ioWeight;
      MemoryHigh = tsCfg.resources.memoryHigh;
      MemoryMax = tsCfg.resources.memoryMax;
    };

    networking.firewall.trustedInterfaces = mkIf tsCfg.trustedInterface [
      config.services.tailscale.interfaceName
    ];
  };
}
