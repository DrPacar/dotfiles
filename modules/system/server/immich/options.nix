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
  options.server.immich = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Immich self-hosted photo and video backup and management solution.";
    };

    port = mkOption {
      type = types.port;
      default = 2283;
      description = "Internal HTTP port on which Immich server listens.";
    };

    subdomain = mkOption {
      type = types.str;
      default = "immich";
      description = "Primary subdomain for Immich (e.g. immich.example.com).";
    };

    aliases = mkOption {
      type = types.listOf types.str;
      default = ["photos"];
      description = "Additional subdomain aliases routed to Immich by the reverse proxy.";
    };

    admin = {
      enable = mkEnableOption "declarative initial Immich admin provisioning via /api/auth/admin-sign-up" // {default = false;};

      name = mkOption {
        type = types.str;
        default = cfg.adminUser;
        description = "Display name of the initial Immich admin user.";
      };

      email = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Static email address for the initial Immich admin user (alternative to emailFile).";
      };

      emailFile = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Runtime file path containing the initial Immich admin email address (e.g. from sops-nix).";
      };

      passwordFile = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Runtime file path containing the initial Immich admin password (e.g. from sops-nix).";
      };
    };

    mediaLocation = mkOption {
      type = types.path;
      default = "/var/lib/immich";
      description = "Filesystem path where Immich stores photos, videos, encoded streams, and thumbnails.";
    };

    hardwareAcceleration = mkOption {
      type = types.bool;
      default = true;
      description = "Enable hardware video transcoding via iGPU (VA-API / QuickSync).";
    };

    accelerationDevice = mkOption {
      type = types.nullOr types.str;
      default = "/dev/dri/renderD128";
      description = "DRM render device path passed to Immich for hardware video transcoding.";
    };

    accelBackend = mkOption {
      type = types.enum [
        "vaapi"
        "qsv"
        "nvenc"
        "rkmpp"
        "disabled"
      ];
      default = "vaapi";
      description = "Hardware transcoding backend passed to Immich FFmpeg config when hardwareAcceleration is true.";
    };

    transcoding = {
      policy = mkOption {
        type = types.enum [
          "all"
          "optimal"
          "bitrate"
          "required"
          "disabled"
        ];
        default = "required";
        description = "When Immich transcodes uploaded videos ('required' preserves compliant 8-bit 4:2:0 H.264/HEVC originals and transcodes incompatible/HDR streams).";
      };

      targetVideoCodec = mkOption {
        type = types.enum [
          "h264"
          "hevc"
          "vp9"
          "av1"
        ];
        default = "h264";
        description = "Target codec used when transcoding incompatible videos.";
      };

      acceptedVideoCodecs = mkOption {
        type = types.listOf (types.enum [
          "h264"
          "hevc"
          "vp9"
          "av1"
        ]);
        default = [
          "h264"
          "hevc"
        ];
        description = "Video codecs accepted without transcoding when pixel format is 8-bit 4:2:0.";
      };

      targetAudioCodec = mkOption {
        type = types.enum [
          "aac"
          "mp3"
          "opus"
          "pcm_s16le"
        ];
        default = "aac";
        description = "Target audio codec for transcoded videos.";
      };

      acceptedAudioCodecs = mkOption {
        type = types.listOf (types.enum [
          "aac"
          "mp3"
          "opus"
          "pcm_s16le"
        ]);
        default = [
          "aac"
          "mp3"
          "opus"
        ];
        description = "Audio codecs accepted without re-encoding.";
      };

      acceptedContainers = mkOption {
        type = types.listOf (types.enum [
          "mov"
          "mp4"
          "ogg"
          "webm"
        ]);
        default = [
          "mov"
          "mp4"
          "ogg"
          "webm"
        ];
        description = "Video containers accepted without remuxing.";
      };

      targetResolution = mkOption {
        type = types.enum [
          "original"
          "2160"
          "1440"
          "1080"
          "720"
          "480"
        ];
        default = "1080";
        description = "Target vertical resolution for transcoded videos.";
      };

      crf = mkOption {
        type = types.ints.between 0 51;
        default = 23;
        description = "Constant quality / rate factor for video transcoding.";
      };

      tonemap = mkOption {
        type = types.enum [
          "hable"
          "mobius"
          "reinhard"
          "disabled"
        ];
        default = "hable";
        description = "HDR-to-SDR tonemapping algorithm when transcoding 10-bit HDR clips.";
      };
    };

    storageTemplate = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Organize library originals into human-readable date directories instead of raw UUID paths.";
      };

      hashVerificationEnabled = mkOption {
        type = types.bool;
        default = true;
        description = "Verify file hashes when migrating or applying storage template paths.";
      };

      template = mkOption {
        type = types.str;
        default = "{{y}}/{{y}}-{{MM}}-{{dd}}/{{filename}}";
        description = "Immich storage template relative path inside library/<user>/.";
      };
    };

    image = {
      thumbnailFormat = mkOption {
        type = types.enum [
          "webp"
          "jpeg"
          "jxl"
        ];
        default = "webp";
        description = "Image format for timeline thumbnails.";
      };

      thumbnailSize = mkOption {
        type = types.ints.positive;
        default = 250;
        description = "Pixel size for timeline thumbnails.";
      };

      thumbnailQuality = mkOption {
        type = types.ints.between 1 100;
        default = 80;
        description = "Compression quality for timeline thumbnails.";
      };

      previewFormat = mkOption {
        type = types.enum [
          "jpeg"
          "webp"
          "jxl"
        ];
        default = "jpeg";
        description = "Image format for full-screen preview images.";
      };

      previewSize = mkOption {
        type = types.ints.positive;
        default = 1440;
        description = "Pixel size for full-screen preview images.";
      };

      previewQuality = mkOption {
        type = types.ints.between 1 100;
        default = 85;
        description = "Compression quality for full-screen preview images.";
      };

      colorspace = mkOption {
        type = types.enum [
          "srgb"
          "p3"
        ];
        default = "p3";
        description = "Color profile used for generated thumbnails and previews ('p3' preserves wide-gamut mobile photos).";
      };
    };

    jobs = {
      thumbnailGeneration = mkOption {
        type = types.ints.positive;
        default = 2;
        description = "Concurrent workers for thumbnail generation.";
      };

      metadataExtraction = mkOption {
        type = types.ints.positive;
        default = 4;
        description = "Concurrent workers for EXIF/metadata extraction.";
      };

      videoConversion = mkOption {
        type = types.ints.positive;
        default = 1;
        description = "Concurrent workers for FFmpeg video transcoding.";
      };

      faceDetection = mkOption {
        type = types.ints.positive;
        default = 1;
        description = "Concurrent workers for facial detection/recognition.";
      };

      smartSearch = mkOption {
        type = types.ints.positive;
        default = 1;
        description = "Concurrent workers for CLIP smart search embeddings.";
      };

      ocr = mkOption {
        type = types.ints.positive;
        default = 1;
        description = "Concurrent workers for image text OCR.";
      };

      backgroundTask = mkOption {
        type = types.ints.positive;
        default = 4;
        description = "Concurrent workers for miscellaneous background tasks.";
      };
    };

    machineLearning = {
      enable = mkEnableOption "Immich machine-learning inference service (CLIP, faces, OCR)" // {default = true;};

      port = mkOption {
        type = types.port;
        default = 3003;
        description = "Internal HTTP port for immich-machine-learning.";
      };

      workers = mkOption {
        type = types.ints.positive;
        default = 1;
        description = "Number of Gunicorn ML workers (keep at 1 on memory-constrained hosts).";
      };

      workerTimeout = mkOption {
        type = types.ints.positive;
        default = 180;
        description = "Timeout in seconds before an idle/hung ML worker is recycled.";
      };

      modelTtl = mkOption {
        type = types.ints.unsigned;
        default = 300;
        description = "Seconds after which unused ML models are unloaded from RAM (0 disables unloading).";
      };

      requestThreads = mkOption {
        type = types.ints.positive;
        default = 2;
        description = "CPU inference thread pool size per ML worker.";
      };

      clipModel = mkOption {
        type = types.str;
        default = "XLM-Roberta-Base-ViT-B-32__laion5b_s13b_b90k";
        description = "CLIP model used for semantic smart search (multilingual DE/EN 512-dim model by default).";
      };

      facialModel = mkOption {
        type = types.str;
        default = "buffalo_l";
        description = "InsightFace model used for face detection and recognition.";
      };
    };

    backup = {
      databaseEnabled = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Immich's built-in periodic PostgreSQL gzip dumps.";
      };

      cronExpression = mkOption {
        type = types.str;
        default = "0 2 * * *";
        description = "Cron schedule for Immich's built-in database dumps.";
      };

      keepLastAmount = mkOption {
        type = types.ints.positive;
        default = 3;
        description = "Number of recent local database dumps retained in <mediaLocation>/backups.";
      };
    };

    nightlyTasksStartTime = mkOption {
      type = types.str;
      default = "01:30";
      description = "HH:MM local time when Immich runs nightly maintenance tasks (memories, DB cleanup, face clustering).";
    };

    trashDays = mkOption {
      type = types.ints.positive;
      default = 30;
      description = "Retention period in days before trashed assets are permanently deleted.";
    };

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "system-immich.slice and services";
      cpuWeight = 60;
      ioWeight = 60;
      memoryHigh = "3G";
      memoryMax = "5G";
    };

    cli = {
      enable = mkEnableOption "the 'immich-ctl' status, health check, and log CLI" // {default = true;};
    };

    watchdog = mkWatchdogOptions {
      inherit lib;
      serviceName = "Immich";
      interval = "2m";
    };

    notifications = mkNotificationOptions {
      inherit lib config;
      serviceName = "Immich";
    };

    extraSettings = mkOption {
      type = types.attrsOf types.anything;
      default = {};
      description = "Additional Immich JSON configuration merged into services.immich.settings.";
    };
  };
}
