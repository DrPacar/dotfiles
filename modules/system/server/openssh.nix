{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf mkOption optionals types;
  cfg = config.server;
  sshCfg = cfg.openssh;
in {
  options.server.openssh = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable hardened OpenSSH daemon for remote server access.";
    };

    port = mkOption {
      type = types.port;
      default = 22;
      description = "Port on which OpenSSH daemon listens.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to automatically open the SSH port in the firewall.";
    };

    allowedInterfaces = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Optional list of interfaces to restrict firewall openings for SSH when openFirewall is true. Empty opens globally.";
    };

    allowedUsers = mkOption {
      type = types.listOf types.str;
      default = [cfg.adminUser];
      description = "List of usernames permitted to authenticate over SSH (empty allows any non-root user).";
    };

    authorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEK+FcUtXmUuiDkdlye5eDnlWipnPwzQmBFVGogWvUlM luka@raindrop"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII9ahMh0Tcn58e2gANWRpyECO/zGO/At2tk7eD70KGxl luka@lighthouse"
      ];
      description = "Authorized SSH public keys for the admin user.";
    };

    allowPasswords = mkOption {
      type = types.bool;
      default = false;
      description = "Whether to allow password authentication (disabled by default for security).";
    };

    allowAgentForwarding = mkOption {
      type = types.bool;
      default = false;
      description = "Whether to permit SSH agent forwarding on incoming sessions.";
    };

    clientAliveInterval = mkOption {
      type = types.ints.unsigned;
      default = 60;
      description = "Seconds between server keepalive probes to prune stale client sessions.";
    };

    clientAliveCountMax = mkOption {
      type = types.ints.positive;
      default = 3;
      description = "Maximum unanswered keepalive probes before disconnecting a stale SSH session.";
    };
  };

  config = mkIf (cfg.enable && sshCfg.enable) {
    services.openssh = {
      enable = true;
      ports = [sshCfg.port];
      openFirewall = sshCfg.openFirewall && (sshCfg.allowedInterfaces == []);

      settings =
        {
          PasswordAuthentication = sshCfg.allowPasswords;
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "no";
          X11Forwarding = false;
          AllowAgentForwarding = sshCfg.allowAgentForwarding;
          MaxAuthTries = 4;
          LoginGraceTime = 30;
          ClientAliveInterval = sshCfg.clientAliveInterval;
          ClientAliveCountMax = sshCfg.clientAliveCountMax;
        }
        // lib.optionalAttrs (!sshCfg.allowPasswords) {
          AuthenticationMethods = "publickey";
        }
        // lib.optionalAttrs (sshCfg.allowedUsers != []) {
          AllowUsers = sshCfg.allowedUsers;
        };
    };

    networking.firewall.interfaces = mkIf (sshCfg.openFirewall && sshCfg.allowedInterfaces != []) (
      lib.genAttrs (lib.filter (i: i != "lo") sshCfg.allowedInterfaces) (_: {
        allowedTCPPorts = [sshCfg.port];
      })
    );

    users.users.${cfg.adminUser}.openssh.authorizedKeys.keys =
      optionals (sshCfg.authorizedKeys != []) sshCfg.authorizedKeys;
  };
}
