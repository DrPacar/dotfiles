{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf mkDefault mapAttrs;
  cfg = config.server.arr;
  inherit (import ../../_lib.nix) secretRef;
in {
  config = mkIf (cfg.enable && cfg.jellyfin.enable) {
    server.arr.jellyfin.users = {
      ${cfg.jellyfin.adminUser} = {
        isAdmin = true;
        passwordSecret = cfg.adminPasswordFile;
        mutable = mkDefault false;
        displayCollectionsView = true;
        audioLanguage = "ger";
        subtitleLanguage = "ger";
        subtitleMode = "OnlyForced";
        rememberAudioSelections = true;
        rememberSubtitleSelections = true;
        enableNextEpisodeAutoPlay = true;
      };
    };

    nixflix.jellyfin.users =
      mapAttrs (_name: u: {
        policy = {
          isAdministrator = u.isAdmin;
          enableCollectionManagement = u.isAdmin;
          inherit (u) enableContentDeletion;
          inherit (u) enableMediaPlayback;
          inherit (u) enableAudioPlaybackTranscoding;
          inherit (u) enableVideoPlaybackTranscoding;
          inherit (u) enablePlaybackRemuxing;
          inherit (u) enableContentDownloading;
          enableAllFolders = true;
          enableAllDevices = true;
        };
        password =
          if (u.passwordSecret != null)
          then (secretRef u.passwordSecret)
          else "";
        inherit (u) mutable;
        configuration = {
          inherit (u) displayCollectionsView;
          audioLanguagePreference = u.audioLanguage;
          playDefaultAudioTrack = false;
          subtitleLanguagePreference = u.subtitleLanguage;
          inherit (u) subtitleMode;
          inherit (u) rememberAudioSelections;
          inherit (u) rememberSubtitleSelections;
          inherit (u) enableNextEpisodeAutoPlay;
        };
      })
      cfg.jellyfin.users;
  };
}
