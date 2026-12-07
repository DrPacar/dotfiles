{
  lib,
  pkgs,
  ...
}: let
  # Helper to associate a list of MIME types with a single desktop file
  assoc = mimes: app: lib.genAttrs mimes (_: app);

  # Routes Spotify web URLs directly to the Spotify desktop app and falls back to Zen Browser
  urlHandlerScript = pkgs.writeShellApplication {
    name = "url-handler";
    text = ''
      if [ $# -eq 1 ]; then
        url="$1"
        if [[ "$url" =~ ^https?://open\.spotify\.com/(intl-[a-zA-Z-]+/)?(track|album|playlist|artist|episode|show|user)/([A-Za-z0-9]+) ]]; then
          spotify_uri="spotify:''${BASH_REMATCH[2]}:''${BASH_REMATCH[3]}"
          if command -v gtk-launch >/dev/null 2>&1 && gtk-launch spotify.desktop "$spotify_uri" 2>/dev/null; then
            exit 0
          elif command -v spotify >/dev/null 2>&1; then
            exec spotify "$spotify_uri"
          fi
        fi
      fi

      if command -v gtk-launch >/dev/null 2>&1; then
        exec gtk-launch zen-beta.desktop "$@"
      fi

      exec zen-beta --name zen-beta "$@"
    '';
  };

  # ============================================================================
  # Default Applications
  # ============================================================================
  apps = {
    browser = "zen-beta.desktop";
    urlHandler = "url-handler.desktop";
    fileManager = "yazi-ghostty.desktop";
    office = "onlyoffice-desktopeditors.desktop";
    textEditor = "nvim.desktop";
    pdfViewer = "org.pwmt.zathura.desktop";
    imageViewer = "imv-dir.desktop";
    mediaPlayer = "mpv.desktop";
    mailClient = "thunderbird.desktop";
    discord = "discord.desktop";
    spotify = "spotify.desktop";
  };

  # ============================================================================
  # MIME Type Collections
  # ============================================================================

  # 1. Web & Links
  browserMimes = [
    "text/html"
    "text/xml"
    "application/xhtml+xml"
    "application/x-xpinstall"
    "x-scheme-handler/about"
    "x-scheme-handler/unknown"
  ];

  webSchemeMimes = [
    "x-scheme-handler/http"
    "x-scheme-handler/https"
  ];

  # 2. Directories (File Manager)
  directoryMimes = [
    "inode/directory"
  ];

  # 3. Office & Documents (OnlyOffice)
  officeMimes = [
    # Word Documents
    "application/msword"
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    "application/vnd.oasis.opendocument.text"
    "application/vnd.oasis.opendocument.text-template"
    "application/rtf"

    # Excel Spreadsheets
    "application/vnd.ms-excel"
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    "application/vnd.oasis.opendocument.spreadsheet"
    "application/vnd.oasis.opendocument.spreadsheet-template"
    "text/csv"

    # PowerPoint Presentations
    "application/vnd.ms-powerpoint"
    "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    "application/vnd.oasis.opendocument.presentation"
    "application/vnd.oasis.opendocument.presentation-template"
  ];

  # 4. Text & Code Files
  textMimes = [
    "text/plain"
    "text/markdown"
    "text/x-log"
    "text/x-shellscript"
    "application/json"
    "application/toml"
    "application/yaml"
    "text/yaml"
    "text/x-nix"
    "text/x-lua"
    "text/x-python"
    "text/x-c"
    "text/x-c++"
    "text/x-java-source"
    "text/x-rust"
  ];

  # 5. PDF & Documents (Zathura)
  pdfMimes = [
    "application/pdf"
    "application/x-pdf"
    "application/oxps"
    "application/vnd.comicbook+zip"
    "application/vnd.comicbook-rar"
    "application/x-cbz"
    "application/x-cbr"
    "application/x-cb7"
    "application/x-cbt"
    "application/postscript"
    "application/x-eps"
    "image/vnd.djvu"
    "image/vnd.djvu+multipage"
  ];

  # 6. Images (imv)
  imageMimes = [
    "image/png"
    "image/jpeg"
    "image/jpg"
    "image/pjpeg"
    "image/webp"
    "image/gif"
    "image/bmp"
    "image/x-bmp"
    "image/tiff"
    "image/tiff-fx"
    "image/svg+xml"
    "image/heif"
    "image/heic"
    "image/avif"
    "image/jxl"
    "image/qoi"
    "image/x-png"
    "image/x-farbfeld"
    "image/x-portable-anymap"
    "image/x-portable-bitmap"
    "image/x-portable-graymap"
    "image/x-portable-pixmap"
    "image/x-tga"
    "image/x-win-bitmap"
    "image/x-xbitmap"
    "image/x-xpixmap"
    "image/vnd.microsoft.icon"
    "image/x-ico"
    "image/x-icon"
  ];

  # 7. Video & Audio (mpv)
  mediaMimes = [
    # Video
    "video/mp4"
    "video/mkv"
    "video/x-matroska"
    "video/webm"
    "video/avi"
    "video/x-msvideo"
    "video/quicktime"
    "video/x-flv"
    "video/mpeg"
    "video/ogg"

    # Audio
    "audio/mpeg"
    "audio/mp3"
    "audio/flac"
    "audio/wav"
    "audio/x-wav"
    "audio/ogg"
    "audio/aac"
    "audio/m4a"
    "audio/opus"
  ];

  # 8. E-Mail
  mailMimes = [
    "x-scheme-handler/mailto"
    "message/rfc822"
  ];

  # 9. App Protocols
  protocolHandlers = {
    "x-scheme-handler/discord" = apps.discord;
    "x-scheme-handler/spotify" = apps.spotify;
  };
in {
  # Opens directories (and reveals files) in yazi inside Ghostty.
  xdg.desktopEntries.yazi-ghostty = {
    name = "Yazi";
    genericName = "File Manager";
    exec = "ghostty --class=org.yazi.yazi -e yazi %f";
    icon = "system-file-manager";
    terminal = false;
    noDisplay = true;
    categories = ["System" "FileManager"];
    mimeType = directoryMimes;
  };

  # Apps reveal files through the org.freedesktop.FileManager1 D-Bus name,
  # which Nautilus claims system-wide. This user-level service file takes
  # precedence and fails at once, so apps fall back to opening the folder
  # via the inode/directory default above (yazi).
  xdg.dataFile."dbus-1/services/org.freedesktop.FileManager1.service".text = ''
    [D-BUS Service]
    Name=org.freedesktop.FileManager1
    Exec=${pkgs.coreutils}/bin/false
  '';

  xdg.desktopEntries.url-handler = {
    name = "URL Handler";
    genericName = "Web URL Dispatcher";
    exec = "${urlHandlerScript}/bin/url-handler %U";
    terminal = false;
    noDisplay = true;
    categories = ["Network"];
    mimeType = webSchemeMimes;
  };

  xdg.mimeApps = {
    enable = true;

    defaultApplications = lib.mkMerge [
      (assoc browserMimes apps.browser)
      (assoc webSchemeMimes apps.urlHandler)
      (assoc directoryMimes apps.fileManager)
      (assoc officeMimes apps.office)
      (assoc textMimes apps.textEditor)
      (assoc pdfMimes apps.pdfViewer)
      (assoc imageMimes apps.imageViewer)
      (assoc mediaMimes apps.mediaPlayer)
      (assoc mailMimes apps.mailClient)
      protocolHandlers
    ];
  };
}
