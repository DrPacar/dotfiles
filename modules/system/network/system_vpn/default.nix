{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) all any elem filter genAttrs hasInfix hasPrefix hasSuffix last mkBefore mkDefault mkForce mkIf mkMerge mkOptionDefault optional removeSuffix splitString stringLength toList;
  cfg = config.networking.systemVPN;
  vpn = import ./_lib.nix {inherit config lib;};
  inherit (import ../../server/_lib.nix) mkNotifyBin;

  # An allowed-interface pattern that also matches the physical NIC would switch the killswitch off
  matchesPhys = pattern:
    if hasSuffix "*" pattern
    then hasPrefix (removeSuffix "*" pattern) vpn.physIface
    else pattern == vpn.physIface;

  # A default route (or a few huge ranges such as 0.0.0.0/1 + 128.0.0.0/1) in
  # lanSubnets would let all traffic leave unencrypted. Real LANs are at most
  # 10.0.0.0/8 (IPv4) or fc00::/7 (IPv6 ULA).
  prefixLength = subnet:
    if hasInfix "/" subnet
    then lib.toInt (last (splitString "/" subnet))
    else null;
  isTooBroad = subnet: let
    len = prefixLength subnet;
  in
    len
    != null
    && (
      if hasInfix ":" subnet
      then len < 7
      else len < 8
    );

  # A bypass entry that names no real service would create an empty unit instead
  isDefinedService = unit: let
    s = config.systemd.services.${removeSuffix ".service" unit};
  in
    s.script != "" || s.serviceConfig ? ExecStart;

  # ---------------------------------------------------------------------------
  # Lifecycle Scripts
  # ---------------------------------------------------------------------------
  postUpScript = pkgs.writeShellApplication {
    name = "system-vpn-post-up";
    runtimeInputs = with pkgs; [
      iproute2
      systemd
      wireguard-tools
      gawk
      coreutils
    ];
    runtimeEnv = vpn.commonEnv;
    text = builtins.readFile ./scripts/post-up.sh;
  };

  postDownScript = pkgs.writeShellApplication {
    name = "system-vpn-post-down";
    runtimeInputs = with pkgs; [
      iproute2
      systemd
      coreutils
    ];
    runtimeEnv = vpn.commonEnv;
    text = builtins.readFile ./scripts/post-down.sh;
  };

  bypassHookScript = pkgs.writeShellApplication {
    name = "system-vpn-bypass-hook";
    runtimeInputs = with pkgs; [
      coreutils
      gnused
      nftables
    ];
    runtimeEnv = {
      inherit (vpn.commonEnv) BYPASS_SET;
    };
    text = builtins.readFile ./scripts/bypass-hook.sh;
  };

  bypassSyncScript = pkgs.writeShellApplication {
    name = "system-vpn-bypass-sync";
    runtimeInputs = with pkgs; [
      systemd
      nftables
    ];
    runtimeEnv = {
      inherit (vpn.commonEnv) BYPASS_UNITS BYPASS_SET;
    };
    text = builtins.readFile ./scripts/bypass-sync.sh;
  };

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (cfg.notifications) enable handler;
    name = "system-vpn-notify";
    title = "System VPN (${cfg.interfaceName})";
  };

  watchdogScript = pkgs.writeShellApplication {
    name = "system-vpn-watchdog";
    runtimeInputs = with pkgs; [
      systemd
      wireguard-tools
      iputils
      gawk
      coreutils
    ];
    runtimeEnv = {
      IFACE = cfg.interfaceName;
      PING_TARGET = cfg.watchdog.pingTarget;
      MAX_AGE = toString cfg.watchdog.maxHandshakeAge;
      GRACE_SEC = toString cfg.watchdog.startupGraceSec;
      NOTIFY_BIN = notifyBin;
    };
    text = builtins.readFile ./scripts/watchdog.sh;
  };
in {
  # Automatically isolate Split-DNS on the matching systemd-networkd physical interface
  # so hosts only need plain DHCP without duplicating UseDNS/DNSDefaultRoute/Domains.
  options.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (netArgs: let
        matchedNames = toList (netArgs.config.matchConfig.Name or []);
        isPhysIface = cfg.physicalInterface != null && elem cfg.physicalInterface matchedNames;
      in {
        config = mkIf (cfg.enable && cfg.splitDns.enable && isPhysIface) {
          networkConfig = {
            DNSDefaultRoute = mkDefault false;
            Domains = cfg.splitDns.localDomains;
          };
          dhcpV4Config.UseDNS = mkDefault false;
          dhcpV6Config.UseDNS = mkDefault false;
        };
      })
    );
  };

  config = mkIf cfg.enable {
    services.resolved.enable = mkIf cfg.splitDns.enable (mkDefault true);
    networking.nameservers = mkIf cfg.splitDns.enable (mkOptionDefault []);
    # -------------------------------------------------------------------------
    # Configuration Sanity Assertions
    # -------------------------------------------------------------------------
    assertions = [
      {
        assertion = cfg.physicalInterface != null && cfg.physicalInterface != "";
        message = "networking.systemVPN: 'networking.systemVPN.physicalInterface' must be explicitly specified (e.g. \"eth0\" or \"eno1\").";
      }
      {
        assertion = cfg.wgConfFile != null;
        message = "networking.systemVPN: 'networking.systemVPN.wgConfFile' must be specified (filesystem path to WireGuard configuration file).";
      }
      {
        assertion = cfg.wgConfFile == null || !(hasPrefix builtins.storeDir cfg.wgConfFile);
        message = "networking.systemVPN: 'wgConfFile' must not point to a path in the Nix store (private keys would be world-readable). Please specify a filesystem path string (e.g. from sops-nix).";
      }
      {
        assertion = !cfg.splitDns.enable || (config.services.resolved.enable or false);
        message = "networking.systemVPN: 'splitDns.enable' requires 'services.resolved.enable = true' to prevent silent DNS leaks to the physical ISP router.";
      }
      {
        # The module manages routing and DNS on systemd-networkd / static hosts only;
        # NetworkManager would rewrite DNS routing on the physical link behind its back.
        assertion = !(config.networking.networkmanager.enable or false);
        message = "networking.systemVPN: NetworkManager is not supported; use systemd-networkd or static networking on this host.";
      }
      {
        assertion = stringLength cfg.interfaceName <= 15;
        message = "networking.systemVPN: 'interfaceName' must be at most 15 characters (Linux interface name limit).";
      }
      {
        assertion = !(any matchesPhys vpn.allowedInterfaces);
        message = "networking.systemVPN: 'extraTunnelInterfaces' / 'trustedInterfaces' must not match the physical interface '${vpn.physIface}' (that would disable the killswitch).";
      }
      {
        assertion = !(any isTooBroad cfg.lanSubnets);
        message = "networking.systemVPN: 'lanSubnets' must not contain a default route or a range broader than /8 (IPv4) or /7 (IPv6); that would disable the killswitch for most of the internet.";
      }
      {
        assertion = cfg.splitDns.useTunnelResolver || config.networking.nameservers != [];
        message = "networking.systemVPN: 'splitDns.useTunnelResolver = false' requires a resolver in 'networking.nameservers' (e.g. a local AdGuard on 127.0.0.1).";
      }
      {
        assertion = all isDefinedService vpn.bypassUnits;
        message = "networking.systemVPN: 'bypass.services' contains a name that is not a defined systemd service: ${toString (filter (u: !(isDefinedService u)) vpn.bypassUnits)}.";
      }
    ];

    # -------------------------------------------------------------------------
    # Split-Tunneling User & Group Management
    # -------------------------------------------------------------------------
    users.groups = mkIf vpn.bypassActive {
      ${cfg.bypass.group} = {
        gid = vpn.bypassGid;
      };
    };

    users.users = mkIf (cfg.bypass.enable && cfg.bypass.users != []) (
      genAttrs cfg.bypass.users (_user: {
        extraGroups = [cfg.bypass.group];
      })
    );

    # -------------------------------------------------------------------------
    # WireGuard Service, Lifecycle Hooks & Health Watchdog
    # -------------------------------------------------------------------------
    networking.wg-quick.interfaces.${cfg.interfaceName} = {
      configFile = cfg.wgConfFile;
    };

    systemd.services = mkMerge [
      # Each bypass service puts its own cgroup into the nftables set before anything
      # else runs (first ExecCondition) and takes it out again when it stops.
      (genAttrs (map (removeSuffix ".service") vpn.bypassUnits) (_name: {
        serviceConfig = {
          ExecCondition = mkBefore ["+${bypassHookScript}/bin/system-vpn-bypass-hook add"];
          ExecStopPost = ["+${bypassHookScript}/bin/system-vpn-bypass-hook del"];
        };
      }))
      {
        # Reloading nftables recreates the table and empties the set; put the
        # cgroups of bypass services that are already running back in.
        system-vpn-bypass-sync = mkIf (vpn.bypassUnits != []) {
          description = "Restore VPN bypass cgroups after nftables (re)loads";
          # multi-user.target too: a live switch starts new units wanted there, but not
          # ones wanted only by nftables.service, and an inactive unit misses the reloads
          wantedBy = ["nftables.service" "multi-user.target"];
          after = ["nftables.service"];
          partOf = ["nftables.service"];
          unitConfig.ReloadPropagatedFrom = ["nftables.service"];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${bypassSyncScript}/bin/system-vpn-bypass-sync";
            ExecReload = "${bypassSyncScript}/bin/system-vpn-bypass-sync";
          };
        };

        "wg-quick-${cfg.interfaceName}" = {
          requires = ["nftables.service"];
          wants = ["network-online.target"] ++ optional vpn.tsActive "tailscaled.service";
          after = ["network-online.target" "nftables.service"] ++ optional vpn.tsActive "tailscaled.service";

          serviceConfig = {
            Restart = "on-failure";
            RestartSec = "5s";
            RestartSteps = 5;
            RestartMaxDelaySec = "1m";

            # Idempotent cleanup before start prevents deadlock if previous teardown was interrupted
            ExecStartPre = [
              "-${pkgs.iproute2}/bin/ip link del dev ${cfg.interfaceName}"
            ];

            ExecStartPost = [
              "+${postUpScript}/bin/system-vpn-post-up"
            ];

            ExecStopPost = [
              "+${postDownScript}/bin/system-vpn-post-down"
            ];
          };

          unitConfig = {
            # Never give up retrying; the watchdog reports a start loop instead
            StartLimitIntervalSec = mkForce 0;
          };
        };

        "${cfg.interfaceName}-watchdog" = mkIf cfg.watchdog.enable {
          description = "Health check and auto-recovery for WireGuard ${cfg.interfaceName}";
          serviceConfig = {
            Type = "oneshot";
            RuntimeDirectory = "system-vpn";
            RuntimeDirectoryMode = "0700";
            RuntimeDirectoryPreserve = "yes";
            ExecStart = "${watchdogScript}/bin/system-vpn-watchdog";
          };
        };
      }
    ];

    systemd.timers."${cfg.interfaceName}-watchdog" = mkIf cfg.watchdog.enable {
      description = "Timer for WireGuard ${cfg.interfaceName} health check";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "2m";
        OnUnitActiveSec = cfg.watchdog.interval;
        RandomizedDelaySec = "10s";
      };
    };
  };
}
