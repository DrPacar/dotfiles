{
  lib,
  config,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  inherit
    (import ../_lib.nix)
    mkNotificationOptions
    mkResourceOptions
    mkWatchdogOptions
    ;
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
      default = false;
      description = ''
        Whether to globally permit guest access for shares where guestOk is true.
        Guest sessions are neither signed nor encrypted and need no password, so every
        device in the allowed networks gets the share's full access.
      '';
    };

    encryption = mkOption {
      type = types.enum ["required" "desired" "off"];
      default = "required";
      description = ''
        SMB3 transport encryption ('server smb encrypt'). "required" refuses clients that
        do not encrypt; guest sessions cannot encrypt, so it needs guestAccess = false.
      '';
    };

    users = mkOption {
      type = types.attrsOf (types.submodule {
        options.passwordFile = mkOption {
          type = types.str;
          description = "Runtime path (not a Nix store path) to a file holding the user's Samba password.";
        };
      });
      default = {};
      example = lib.literalExpression ''{ alice.passwordFile = config.sops.secrets.smb_password.path; }'';
      description = ''
        Samba accounts, kept in sync before smbd starts: missing ones are added, passwords
        updated, and accounts no longer listed here removed. Each name must be an
        existing Unix user.
      '';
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

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "system-samba.slice";
      cpuWeight = 60;
      ioWeight = 70;
      memoryHigh = "512M";
      memoryMax = "1G";
    };

    cli.enable = mkEnableOption "samba-ctl CLI helper for status, health checks, sessions, and logs" // {default = true;};

    watchdog = mkWatchdogOptions {
      inherit lib;
      serviceName = "Samba SMB";
    };

    notifications = mkNotificationOptions {
      inherit lib config;
      serviceName = "Samba";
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
            default = false;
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
      default = {};
      description = "Declarative specification of Samba shares.";
    };
  };
}
