{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  cfg = config.server;
in {
  options.server.paperless = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Paperless-ngx self-hosted document management system.";
    };

    port = mkOption {
      type = types.port;
      default = 28981;
      description = "Internal HTTP port on which Paperless web server listens.";
    };

    subdomain = mkOption {
      type = types.str;
      default = "paperless";
      description = "Primary subdomain for Paperless (e.g. paperless.example.com).";
    };

    aliases = mkOption {
      type = types.listOf types.str;
      default = ["docs"];
      description = "Additional subdomain aliases routed to Paperless and permitted in ALLOWED_HOSTS / CSRF.";
    };

    extraHosts = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Additional hostnames allowed in PAPERLESS_ALLOWED_HOSTS.";
    };

    dataDir = mkOption {
      type = types.path;
      default = "/var/lib/paperless";
      description = "Directory to store Paperless database, search index, and configuration.";
    };

    mediaDir = mkOption {
      type = types.path;
      default = "/var/lib/paperless/media";
      description = "Directory to store the original and archived PDF documents.";
    };

    consumptionDir = mkOption {
      type = types.path;
      default = "/var/lib/paperless/consume";
      description = "Directory watched by the consumer for newly scanned or dropped documents.";
    };

    consumptionDirIsPublic = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to allow other users to write new files into the consumption folder.";
    };

    passwordFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Optional file containing the initial admin password. When set, provisions admin user automatically.";
    };

    enableUpdateCheck = mkOption {
      type = types.bool;
      default = false;
      description = "Whether Paperless-ngx queries upstream for newer releases in the web UI (disabled on declarative NixOS hosts).";
    };

    database = {
      engine = mkOption {
        type = types.enum [
          "postgresql"
          "sqlite"
        ];
        default = "postgresql";
        description = ''
          Database backend for Paperless-ngx ('postgresql' provisions a local PostgreSQL DB cleanly; 'sqlite' uses an embedded file).
        '';
      };
    };

    officeSupport = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Apache Tika and Gotenberg integration for consuming Office (.docx/.xlsx/.odt) and email (.eml) files.";
      };

      tikaPort = mkOption {
        type = types.port;
        default = 9998;
        description = "Localhost TCP port for Apache Tika server.";
      };

      gotenbergPort = mkOption {
        type = types.port;
        default = 28982;
        description = "Localhost TCP port for Gotenberg API server (avoids common 3000 port conflicts).";
      };
    };

    ocrLanguage = mkOption {
      type = types.str;
      default = "deu+eng";
      description = "Tesseract OCR languages to enable for document scanning (e.g. deu+eng).";
    };

    ocr = {
      mode = mkOption {
        type = types.enum [
          "auto"
          "force"
          "redo"
          "off"
        ];
        default = "auto";
        description = "Paperless OCR mode ('auto' preserves existing digital text and OCRs scanned pages).";
      };

      outputType = mkOption {
        type = types.enum [
          "pdf"
          "pdfa"
          "pdfa-1"
          "pdfa-2"
          "pdfa-3"
        ];
        default = "pdfa";
        description = "Output format for archived documents.";
      };

      clean = mkOption {
        type = types.enum [
          "clean"
          "clean-final"
          "none"
        ];
        default = "clean";
        description = "Pre-OCR page cleaning mode (unpaper).";
      };

      deskew = mkOption {
        type = types.bool;
        default = true;
        description = "Automatically straighten crooked scanned pages during OCR.";
      };

      rotatePages = mkOption {
        type = types.bool;
        default = true;
        description = "Automatically rotate sideways or upside-down scanned pages using OCR orientation detection.";
      };

      rotatePagesThreshold = mkOption {
        type = types.numbers.positive;
        default = 12.0;
        description = "Minimum confidence threshold before auto-rotating a page.";
      };

      optimize = mkOption {
        type = types.ints.between 0 3;
        default = 1;
        description = "OCRmyPDF lossless compression optimization level (0 = none, 1 = safe lossless, 2-3 = lossy/slower).";
      };

      imageCompression = mkOption {
        type = types.enum [
          "auto"
          "jpeg"
          "lossless"
        ];
        default = "auto";
        description = "OCRmyPDF image compression inside PDF/A archives ('auto' picks JBIG2 for B/W and JPEG for color photos).";
      };

      dateOrder = mkOption {
        type = types.enum [
          "DMY"
          "MDY"
          "YMD"
        ];
        default = "DMY";
        description = "Preferred ambiguous date parsing order (DMY matches European DD.MM.YYYY documents).";
      };

      dateParserLanguages = mkOption {
        type = types.nullOr types.str;
        default = "de+en";
        description = "Plus-separated ISO 639-1 languages used by dateparser when extracting document dates (e.g. 'de+en').";
      };

      imageDpi = mkOption {
        type = types.nullOr types.ints.positive;
        default = 300;
        description = "Fallback DPI assumed for raster images without embedded DPI metadata during OCR.";
      };
    };

    workers = {
      taskWorkers = mkOption {
        type = types.ints.positive;
        default = 2;
        description = "Number of concurrent Celery OCR/import workers.";
      };

      threadsPerWorker = mkOption {
        type = types.ints.positive;
        default = 2;
        description = "Threads allocated per OCR worker (OMP/Tesseract thread limit).";
      };
    };

    filenameFormat = mkOption {
      type = types.nullOr types.str;
      default = "{{ correspondent }}/{{ created_year }}/{{ created_year }}-{{ created_month }}-{{ created_day }} - {{ title }}";
      description = "Archive file naming template inside mediaDir (set to null to use numeric IDs).";
    };

    filenameFormatRemoveNone = mkOption {
      type = types.bool;
      default = true;
      description = "Omit missing placeholders instead of writing '-none-' directories in archived paths.";
    };

    consumer = {
      recursive = mkOption {
        type = types.bool;
        default = true;
        description = "Recursively watch subdirectories inside consumptionDir.";
      };

      deleteDuplicates = mkOption {
        type = types.bool;
        default = true;
        description = "Automatically delete duplicate documents dropped into consumptionDir.";
      };

      subdirsAsTags = mkOption {
        type = types.bool;
        default = false;
        description = "Automatically assign consumption subdirectory names as tags.";
      };

      ignorePatterns = mkOption {
        type = types.listOf types.str;
        default = [
          "^~\\$.*"
          ".*\\.tmp$"
          ".*\\.part$"
          ".*\\.crdownload$"
          ".*\\.partial$"
          ".*~$"
        ];
        description = "Python regex patterns (matched against filename) ignored by the Paperless document consumer in addition to upstream defaults.";
      };
    };

    exporter = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable scheduled portable Paperless document exports (database-independent recovery backup).";
      };

      directory = mkOption {
        type = types.path;
        default = "/var/lib/paperless/export";
        description = "Destination directory for automated Paperless document exports.";
      };

      calendar = mkOption {
        type = types.nullOr types.str;
        default = "03:15:00";
        description = "systemd OnCalendar schedule for automated document exports (null disables the timer).";
      };
    };

    resources = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enforce cgroup CPU, I/O, and memory limits on system-paperless.slice and workers.";
      };

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 50;
        description = "Relative CPU weight for system-paperless.slice during OCR spikes.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 50;
        description = "Relative block I/O weight for system-paperless.slice.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = "2G";
        description = "Soft memory ceiling for system-paperless.slice.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = "3500M";
        description = "Hard memory ceiling for system-paperless.slice to protect the host during heavy OCR/Office jobs.";
      };
    };

    cli = {
      enable = mkEnableOption "the 'paperless-ctl' status, health check, and management CLI" // {default = true;};
    };

    watchdog = {
      enable = mkEnableOption "automated watchdog monitoring Paperless health and reviving failed units" // {default = true;};

      interval = mkOption {
        type = types.str;
        default = "2m";
        description = "Interval between Paperless watchdog checks (systemd timer syntax).";
      };

      failureThreshold = mkOption {
        type = types.ints.positive;
        default = 3;
        description = "Consecutive HTTP probe failures before restarting paperless-web.service.";
      };
    };

    notifications = {
      enable = mkOption {
        type = types.bool;
        default = config.server.notify.enable or false;
        description = "Enable alerts via server.notify when Paperless services fail or freeze.";
      };

      handler = mkOption {
        type = types.nullOr (types.either types.str types.package);
        default = null;
        description = "Custom notification handler invoked by the Paperless watchdog.";
      };
    };

    extraSettings = mkOption {
      type = types.attrsOf types.anything;
      default = {};
      description = "Extra Paperless settings passed to services.paperless.settings.";
    };
  };
}
