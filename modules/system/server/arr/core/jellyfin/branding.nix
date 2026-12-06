{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf optionalAttrs;
  cfg = config.server.arr;
  brand = cfg.jellyfin.branding;
in {
  config = mkIf (cfg.enable && cfg.jellyfin.enable) {
    nixflix.jellyfin.branding =
      {
        customCss = mkIf cfg.jellyfin.theme.enable cfg.jellyfin.theme.customCss;
        inherit (brand) loginDisclaimer;
        inherit (brand) splashscreenEnabled;
      }
      // optionalAttrs (brand.splashscreenLocation != null) {
        inherit (brand) splashscreenLocation;
      };
  };
}
