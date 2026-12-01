{
  lib,
  config,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  cfg = config.server;
in {
  options.server.samba = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Samba (SMB) file server for cross-device network file sharing.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to automatically open Samba (and optional WSDD) ports in the firewall.";
    };

    wsdd = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Web Services Dynamic Discovery (wsdd) for automatic network discovery in Windows and GNOME/Nautilus.";
    };

    wsddInterface = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Optional single network interface to which wsdd binds and restricts discovery traffic (recommended: primary LAN interface).";
    };

    interfaces = mkOption {
      type = types.listOf types.str;
      default = [];
      description = ''
        Optional list of trusted network interfaces allowed to receive SMB traffic
        via scoped firewall rules. Pair with 'hostsAllow' for application-level ACLs,
        or enable 'bindInterfacesOnly' if no TUN/Point-to-Point interfaces are included.
      '';
    };

    bindInterfacesOnly = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Pass 'interfaces' + 'bind interfaces only = yes' to smbd. Keep false when
        serving over TUN/Point-to-Point VPN interfaces such as tailscale0, which
        smbd's socket binding enumerator ignores.
      '';
    };

    hostsAllow = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Optional Samba 'hosts allow' ACL prefixes/CIDRs (e.g. ['127.' '192.168.0.' '100.64.']).";
    };

    disableNetbios = mkOption {
      type = types.bool;
      default = true;
      description = "Disable legacy NetBIOS (nmbd daemon, UDP 137/138, TCP 139) and serve SMB exclusively over TCP port 445.";
    };

    enableWinbindd = mkOption {
      type = types.bool;
      default = false;
      description = "Enable samba-winbindd for Active Directory / NT4 domain ID mapping (unnecessary for standalone security = user servers).";
    };

    guestAccess = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to globally permit guest access for shares where guestOk is true.";
    };

    minProtocol = mkOption {
      type = types.str;
      default = "SMB2_10";
      description = "Minimum SMB dialect negotiated by the server.";
    };

    maxProtocol = mkOption {
      type = types.str;
      default = "SMB3_11";
      description = "Maximum SMB dialect negotiated by the server.";
    };

    performance = {
      aio = mkOption {
        type = types.bool;
        default = true;
        description = "Enable asynchronous POSIX I/O (aio read/write size = 1) in smbd.";
      };

      sendfile = mkOption {
        type = types.bool;
        default = true;
        description = "Use zero-copy kernel sendfile() for eligible read transfers.";
      };

      minReceivefileSize = mkOption {
        type = types.ints.unsigned;
        default = 16384;
        description = "Minimum payload size in bytes for kernel splice/recvfile zero-copy writes (0 disables).";
      };

      tcpNoDelay = mkOption {
        type = types.bool;
        default = true;
        description = "Set TCP_NODELAY and IPTOS_LOWDELAY socket options to reduce metadata latency.";
      };

      multichannel = mkOption {
        type = types.bool;
        default = true;
        description = "Enable SMB3 multichannel support for multi-queue/parallel client transfers.";
      };

      deadtime = mkOption {
        type = types.ints.unsigned;
        default = 15;
        description = "Minutes of inactivity before idle SMB sessions with no open files are closed.";
      };

      disablePrinting = mkOption {
        type = types.bool;
        default = true;
        description = "Disable printer share enumeration and SPOOLSS subsystem overhead.";
      };
    };

    resources = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enforce systemd cgroup CPU, I/O, and memory guardrails on system-samba.slice.";
      };

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 60;
        description = "Systemd CPUWeight for system-samba.slice.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 70;
        description = "Systemd IOWeight for system-samba.slice.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = "512M";
        description = "Systemd MemoryHigh throttle threshold for system-samba.slice.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = "1G";
        description = "Systemd MemoryMax hard ceiling for system-samba.slice.";
      };
    };

    cli.enable = mkEnableOption "samba-ctl CLI helper for status, health checks, sessions, and logs" // {default = true;};

    watchdog = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable periodic Samba health checks with automatic recovery and alerts.";
      };

      interval = mkOption {
        type = types.str;
        default = "3m";
        description = "Interval between Samba watchdog checks.";
      };

      failureThreshold = mkOption {
        type = types.ints.positive;
        default = 3;
        description = "Consecutive failed SMB probes before samba-smbd.service is restarted.";
      };
    };

    notifications = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Send failure and recovery notifications via server.notify when enabled.";
      };

      handler = mkOption {
        type = types.nullOr (types.either types.str types.package);
        default = null;
        description = "Optional custom notification command accepting '<message>' '<tag>'.";
      };
    };

    extraGlobalConfig = mkOption {
      type = types.attrsOf types.str;
      default = {};
      description = "Additional global smb.conf settings merged into services.samba.settings.global.";
    };

    shares = mkOption {
      type = types.attrsOf (types.submodule ({name, ...}: {
        options = {
          path = mkOption {
            type = types.path;
            description = "Filesystem path to the shared directory.";
          };

          readOnly = mkOption {
            type = types.bool;
            default = false;
            description = "Whether the share is read-only.";
          };

          browseable = mkOption {
            type = types.bool;
            default = true;
            description = "Whether the share is visible in network browse lists.";
          };

          guestOk = mkOption {
            type = types.bool;
            default = true;
            description = "Whether guests are allowed to access this specific share (requires guestAccess = true).";
          };

          validUsers = mkOption {
            type = types.listOf types.str;
            default = [cfg.adminUser];
            description = "List of users allowed to access the share. Set to [] to allow all authenticated users.";
          };

          forceUser = mkOption {
            type = types.nullOr types.str;
            default = cfg.adminUser;
            description = "Force created/modified files to be owned by this user (set to null to disable).";
          };

          forceGroup = mkOption {
            type = types.nullOr types.str;
            default = "users";
            description = "Force created/modified files to be owned by this group (set to null to disable).";
          };

          comment = mkOption {
            type = types.str;
            default = name;
            description = "Comment / description for the share.";
          };

          extraConfig = mkOption {
            type = types.attrsOf types.str;
            default = {};
            description = "Additional key-value settings for this share.";
          };
        };
      }));
      default = {
        data = {
          path = "/data";
          comment = "Data Storage";
          readOnly = false;
          guestOk = true;
          forceUser = cfg.adminUser;
          forceGroup = "users";
        };
      };
      description = "Declarative specification of Samba shares.";
    };
  };
}
