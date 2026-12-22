# Shared values for server.bark (prefixed with '_' so lib/mod.nix does not import it as a module).
{config, ...}: let
  cfg = config.server;
  barkCfg = cfg.bark;
in {
  publicUrl =
    if cfg.domain != null
    then "https://${barkCfg.subdomain}.${cfg.domain}"
    else "http://127.0.0.1:${toString barkCfg.port}";

  # Forwarding needs a message source and at least one device to deliver to
  bridgeActive = barkCfg.bridge.enable && cfg.notify.enable && barkCfg.bridge.deviceKeysFile != null;
}
