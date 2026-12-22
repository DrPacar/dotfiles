{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  inherit (import ../_lib.nix) mkResourceOptions;
  notifyCfg = config.server.notify;
in {
  options.server.bark = {
    enable = mkEnableOption "the self-hosted Bark push server (direct APNs delivery to the Bark iOS app)";

    port = mkOption {
      type = types.port;
      default = 8087;
      description = "Loopback port bark-server listens on; Caddy publishes it at the subdomain.";
    };

    subdomain = mkOption {
      type = types.str;
      default = "bark";
      description = "Subdomain the Bark iOS app registers with (`https://<subdomain>.<server.domain>`).";
    };

    bridge = {
      enable = mkOption {
        type = types.bool;
        default = notifyCfg.enable;
        defaultText = lib.literalExpression "config.server.notify.enable";
        description = ''
          Forward every message of the ntfy topics in `topics` to Bark. ntfy stays the
          single broker all services publish to (web UI, history); Bark only delivers
          them to the iPhone without the ntfy.sh upstream detour.
        '';
      };

      topics = mkOption {
        type = types.nonEmptyListOf types.str;
        default = [notifyCfg.alertTopic notifyCfg.topic];
        defaultText = lib.literalExpression "[config.server.notify.alertTopic config.server.notify.topic]";
        description = "ntfy topics to forward. The topic becomes the notification group in the Bark app.";
      };

      deviceKeysFile = mkOption {
        type = types.nullOr types.path;
        default = config.sops.secrets.bark_device_keys.path or null;
        defaultText = lib.literalExpression "config.sops.secrets.bark_device_keys.path or null";
        description = ''
          File with the Bark device keys to deliver to, one per line (`#` comments allowed).
          The Bark app shows the key after adding this server. The bridge stays off while
          this is null, so the server can be deployed before any device is registered.
        '';
      };
    };

    cli.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Install the `bark-ctl` helper (check, test).";
    };

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "bark-server.service";
      cpuWeight = 50;
      ioWeight = 50;
      memoryHigh = "64M";
      memoryMax = "128M";
    };
  };
}
