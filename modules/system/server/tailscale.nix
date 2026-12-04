{
  config,
  lib,
  ...
}: let
  inherit (lib) boolToString mkIf mkOption types;
  inherit (import ./_lib.nix) mkResourceOptions mkResourceServiceConfig;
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

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "tailscaled.service";
      cpuWeight = 80;
      ioWeight = 80;
      memoryHigh = "128M";
      memoryMax = "256M";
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

    systemd.services.tailscaled.serviceConfig = mkResourceServiceConfig lib tsCfg.resources;

    server.services.tailscale = {
      name = "Tailscale";
      health = {
        units = ["tailscaled.service"];
        # Applies operator/DNS/route flags; a failure silently keeps stale settings
        notifyUnits = ["tailscaled-set.service"];
        # Pure LocalAPI liveness: answered by tailscaled regardless of login state
        # or coordination-server reachability.
        probes = [
          {
            name = "LocalAPI";
            type = "command";
            command = ["${config.services.tailscale.package}/bin/tailscale" "version" "--daemon"];
            timeout = 10;
          }
        ];
        failureThreshold = 5;
      };
    };

    networking.firewall.trustedInterfaces = mkIf tsCfg.trustedInterface [
      config.services.tailscale.interfaceName
    ];

    server.infraChecks = [
      {
        key = "tailscale";
        label = "Tailscale";
        type = "iface";
        iface = config.services.tailscale.interfaceName;
        order = 30;
      }
    ];
  };
}
