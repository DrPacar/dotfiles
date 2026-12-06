{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  sys = cfg.jellyfin.system;
  tp = sys.trickplay;
in {
  config = mkIf (cfg.enable && cfg.jellyfin.enable) {
    nixflix.jellyfin.system = {
      inherit (sys) enableGroupingMoviesIntoCollections;
      trickplayOptions = {
        enableHwAcceleration = cfg.jellyfin.hardwareAcceleration != "none";
        enableHwEncoding = cfg.jellyfin.hardwareAcceleration != "none";
        inherit (tp) processThreads;
        inherit (tp) processPriority;
        inherit (tp) scanBehavior;
        inherit (tp) interval;
        inherit (tp) widthResolutions;
        inherit (tp) tileWidth;
        inherit (tp) tileHeight;
        inherit (tp) qscale;
        inherit (tp) jpegQuality;
      };
    };
  };
}
