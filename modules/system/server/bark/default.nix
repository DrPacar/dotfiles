{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkMerge optional;
  inherit (import ../_lib.nix) mkHardenedServiceConfig mkResourceServiceConfig;
  cfg = config.server;
  barkCfg = cfg.bark;
  bridgeCfg = barkCfg.bridge;
  notifyCfg = cfg.notify;
  authCfg = notifyCfg.auth;
  bark = import ./_lib.nix {inherit config;};
in {
  config = mkIf (cfg.enable && barkCfg.enable) {
    assertions = [
      {
        assertion = !bridgeCfg.enable || notifyCfg.enable;
        message = "server.bark.bridge: forwarding needs server.notify.enable (ntfy is the message source).";
      }
      {
        assertion = bridgeCfg.deviceKeysFile == null || !(lib.hasPrefix builtins.storeDir (toString bridgeCfg.deviceKeysFile));
        message = "server.bark.bridge: 'deviceKeysFile' must not be a Nix store path (device keys are push credentials).";
      }
    ];

    warnings = optional (bridgeCfg.enable && bridgeCfg.deviceKeysFile == null) ''
      server.bark: no device keys configured, ntfy messages are not forwarded yet.
      Register the Bark app with ${bark.publicUrl} and store its key in the
      sops secret 'bark_device_keys'.
    '';

    systemd.services.bark-server = {
      description = "Bark push server (APNs relay for the Bark iOS app)";
      wants = ["network-online.target"];
      after = ["network-online.target"];
      wantedBy = ["multi-user.target"];

      environment = {
        BARK_SERVER_ADDRESS = "127.0.0.1:${toString barkCfg.port}";
        BARK_SERVER_DATA_DIR = "/var/lib/bark-server";
        # Caddy terminates TLS; log the real client instead of 127.0.0.1
        BARK_SERVER_PROXY_HEADER = "X-Forwarded-For";
      };

      serviceConfig = mkMerge [
        {
          Type = "exec";
          ExecStart = lib.getExe' pkgs.bark-server "bark-server";
          Restart = "on-failure";
          RestartSec = "5s";
          DynamicUser = true;
          StateDirectory = "bark-server";
          UMask = "0077";
        }
        (mkHardenedServiceConfig {
          inherit lib;
          capabilities = [];
        })
        (mkResourceServiceConfig lib barkCfg.resources)
      ];
    };

    systemd.services.bark-bridge = mkIf bark.bridgeActive {
      description = "Forward ntfy messages to Bark";
      wants = ["ntfy-sh.service" "bark-server.service"];
      after = ["ntfy-sh.service" "bark-server.service"];
      wantedBy = ["multi-user.target"];

      environment =
        {
          NTFY_URL = "http://127.0.0.1:${toString notifyCfg.port}";
          NTFY_TOPICS = lib.concatStringsSep "," bridgeCfg.topics;
          BARK_URL = "http://127.0.0.1:${toString barkCfg.port}";
          PYTHONUNBUFFERED = "1";
        }
        // lib.optionalAttrs authCfg.enable {
          NTFY_USER = authCfg.adminUser;
        };

      serviceConfig =
        {
          Type = "exec";
          ExecStart = "${pkgs.python3}/bin/python3 ${./scripts/bark-bridge.py}";
          Restart = "always";
          RestartSec = "5s";
          DynamicUser = true;
          StateDirectory = "bark-bridge";
          UMask = "0077";
          LoadCredential =
            ["bark-device-keys:${toString bridgeCfg.deviceKeysFile}"]
            ++ optional authCfg.enable "ntfy-password:${toString authCfg.passwordFile}";
          MemoryHigh = "48M";
          MemoryMax = "96M";
        }
        // mkHardenedServiceConfig {
          inherit lib;
          capabilities = [];
        };
    };

    # Device registrations (device key -> APNs token); without them every
    # iPhone has to be re-added in the app after a restore.
    server.backup.paths = ["/var/lib/private/bark-server"];

    server.services.bark = {
      name = "Bark";
      inherit (barkCfg) port subdomain;
      proxy.enable = true;
      monitors = [
        {
          name = "Bark";
          type = "http";
          path = "/healthz";
          group = "Server & Cloud";
          order = 135;
        }
      ];
      check = {
        enable = barkCfg.cli.enable;
        order = 71;
        label = "bark check";
        command = ["bark-ctl" "check"];
      };
      health = {
        units = ["bark-server.service"] ++ optional bark.bridgeActive "bark-bridge.service";
      };
    };
  };
}
