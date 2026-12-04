{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf optionalAttrs;
  cfg = config.server;
  pCfg = cfg.paperless;
  pl = import ./_lib.nix {inherit config lib pkgs;};
in {
  config = mkIf (cfg.enable && pCfg.enable) {
    nixpkgs.overlays = [
      (_final: prev: {
        paperless-ngx =
          (prev.paperless-ngx.override {
            extraPythonPackageOverrides = _pyFinal: pyPrev: {
              # Gotenberg 9 replaced the 'pdfa' form field with 'stages' remediate ops
              # and moved /forms/pdfengines/merge -> /forms/pdf/merge (or /forms/pdf/pipe with stages).
              gotenberg-client = pyPrev.gotenberg-client.overridePythonAttrs (old: {
                patches =
                  (old.patches or [])
                  ++ lib.optional (
                    lib.versionAtLeast (prev.gotenberg.version or "0") "9"
                    && lib.versionOlder (old.version or "0") "2.0"
                  )
                  ./gotenberg-9-compat.patch;
              });
            };
          }).overrideAttrs (old: {
            pythonRelaxDeps = (old.pythonRelaxDeps or []) ++ ["torch"];
            # These 5 mocked unit tests assert Gotenberg 8 form fields/URLs superseded by our Gotenberg 9 patch.
            disabledTests =
              (old.disabledTests or [])
              ++ lib.optionals (lib.versionAtLeast (prev.gotenberg.version or "0") "9") [
                "test_generate_pdf_from_html_with_pdfa"
                "test_generate_pdf_html_email"
                "test_generate_pdf_html_email_merge_failure"
                "test_generate_pdf_layout_options"
                "test_request_pdf_a_format"
              ];
          });
      })
    ];

    assertions = let
      consumeStr = toString pCfg.consumptionDir;
      mediaStr = toString pCfg.mediaDir;
      exportStr = toString pCfg.exporter.directory;
      overlapsConsume = dir: dir == consumeStr || (pCfg.consumer.recursive && lib.hasPrefix "${consumeStr}/" dir);
    in [
      {
        assertion = pCfg.passwordFile == null || !(lib.hasPrefix builtins.storeDir (toString pCfg.passwordFile));
        message = "server.paperless: 'passwordFile' must not point to a path in the Nix store (secrets would be world-readable).";
      }
      {
        assertion =
          !pCfg.officeSupport.enable
          || (
            pCfg.port
            != pCfg.officeSupport.tikaPort
            && pCfg.port != pCfg.officeSupport.gotenbergPort
            && pCfg.officeSupport.tikaPort != pCfg.officeSupport.gotenbergPort
          );
        message = "server.paperless: 'port', 'officeSupport.tikaPort', and 'officeSupport.gotenbergPort' must use distinct TCP ports.";
      }
      {
        assertion = !(overlapsConsume mediaStr) && (!pCfg.exporter.enable || !(overlapsConsume exportStr));
        message = "server.paperless: 'consumptionDir' must not overlap 'mediaDir' or 'exporter.directory' (would cause recursive re-ingestion).";
      }
    ];

    services.paperless = {
      enable = true;
      address = "127.0.0.1";
      port = pCfg.port;
      dataDir = pCfg.dataDir;
      mediaDir = pCfg.mediaDir;
      consumptionDir = pCfg.consumptionDir;
      consumptionDirIsPublic = pCfg.consumptionDirIsPublic;
      passwordFile = mkIf (pCfg.passwordFile != null) pCfg.passwordFile;
      configureTika = pCfg.officeSupport.enable;

      database.createLocally = pl.usePostgres;

      exporter = {
        enable = pCfg.exporter.enable;
        directory = pCfg.exporter.directory;
        onCalendar = pCfg.exporter.calendar;
        settings = {
          compare-checksums = true;
          delete = true;
        };
      };

      settings =
        {
          PAPERLESS_URL = pl.externalUrl;
          PAPERLESS_ALLOWED_HOSTS = lib.concatStringsSep "," pl.allowedHostsList;
          PAPERLESS_CSRF_TRUSTED_ORIGINS = lib.concatStringsSep "," pl.csrfTrustedOriginsList;
          PAPERLESS_CORS_ALLOWED_HOSTS = lib.concatStringsSep "," pl.csrfTrustedOriginsList;
          PAPERLESS_USE_X_FORWARDED_HOST = true;
          PAPERLESS_USE_X_FORWARDED_PORT = true;
          PAPERLESS_PROXY_SSL_HEADER = [
            "HTTP_X_FORWARDED_PROTO"
            "https"
          ];
          PAPERLESS_TIME_ZONE =
            if (config.time.timeZone or null) != null
            then config.time.timeZone
            else "UTC";
          PAPERLESS_DB_READ_CACHE_ENABLED = true;
          PAPERLESS_ENABLE_UPDATE_CHECK = pCfg.enableUpdateCheck;

          PAPERLESS_TASK_WORKERS = pCfg.workers.taskWorkers;
          PAPERLESS_THREADS_PER_WORKER = pCfg.workers.threadsPerWorker;

          PAPERLESS_OCR_LANGUAGE = pCfg.ocrLanguage;
          PAPERLESS_OCR_MODE = pCfg.ocr.mode;
          PAPERLESS_OCR_OUTPUT_TYPE = pCfg.ocr.outputType;
          PAPERLESS_OCR_CLEAN = pCfg.ocr.clean;
          PAPERLESS_OCR_DESKEW = pCfg.ocr.deskew;
          PAPERLESS_OCR_ROTATE_PAGES = pCfg.ocr.rotatePages;
          PAPERLESS_OCR_ROTATE_PAGES_THRESHOLD = pCfg.ocr.rotatePagesThreshold;
          PAPERLESS_OCR_USER_ARGS = {
            optimize = pCfg.ocr.optimize;
            pdfa_image_compression = pCfg.ocr.imageCompression;
          };
          PAPERLESS_DATE_ORDER = pCfg.ocr.dateOrder;

          PAPERLESS_FILENAME_FORMAT_REMOVE_NONE = pCfg.filenameFormatRemoveNone;

          PAPERLESS_CONSUMER_RECURSIVE = pCfg.consumer.recursive;
          PAPERLESS_CONSUMER_DELETE_DUPLICATES = pCfg.consumer.deleteDuplicates;
          PAPERLESS_CONSUMER_SUBDIRS_AS_TAGS = pCfg.consumer.subdirsAsTags;
          PAPERLESS_CONSUMER_IGNORE_PATTERNS = pCfg.consumer.ignorePatterns;
        }
        // optionalAttrs (pCfg.ocr.dateParserLanguages != null) {
          PAPERLESS_DATE_PARSER_LANGUAGES = pCfg.ocr.dateParserLanguages;
        }
        // optionalAttrs (pCfg.ocr.imageDpi != null) {
          PAPERLESS_OCR_IMAGE_DPI = pCfg.ocr.imageDpi;
        }
        // optionalAttrs (pCfg.passwordFile != null) {
          PAPERLESS_ADMIN_USER = cfg.adminUser;
        }
        // optionalAttrs (pCfg.filenameFormat != null) {
          PAPERLESS_FILENAME_FORMAT = pCfg.filenameFormat;
        }
        // pCfg.extraSettings;
    };

    services.tika.port = mkIf pCfg.officeSupport.enable pCfg.officeSupport.tikaPort;
    services.gotenberg.port = mkIf pCfg.officeSupport.enable pCfg.officeSupport.gotenbergPort;

    systemd.tmpfiles.settings."10-paperless" = mkIf pCfg.exporter.enable {
      "${pCfg.exporter.directory}".d = {
        mode = "0750";
        user = config.services.paperless.user;
        group = config.services.paperless.group;
      };
    };

    systemd.slices.system-paperless = mkIf pCfg.resources.enable {
      sliceConfig = {
        CPUWeight = pCfg.resources.cpuWeight;
        IOWeight = pCfg.resources.ioWeight;
        MemoryHigh = pCfg.resources.memoryHigh;
        MemoryMax = pCfg.resources.memoryMax;
      };
    };

    systemd.services = lib.mkMerge [
      (mkIf pCfg.resources.enable {
        paperless-web.serviceConfig = {
          MemoryHigh = "768M";
          MemoryMax = "1280M";
          RestartSec = "15s";
        };
        paperless-task-queue.serviceConfig = {
          MemoryHigh = "1536M";
          MemoryMax = "2560M";
          RestartSec = "15s";
        };
        paperless-scheduler.serviceConfig = {
          MemoryHigh = "384M";
          MemoryMax = "768M";
          RestartSec = "15s";
        };
        paperless-consumer.serviceConfig = {
          MemoryHigh = "256M";
          MemoryMax = "512M";
          RestartSec = "15s";
        };
        redis-paperless.serviceConfig = {
          Slice = "system-paperless.slice";
          MemoryHigh = "256M";
          MemoryMax = "512M";
          Restart = "on-failure";
          RestartSec = "10s";
        };
      })
      (mkIf (pCfg.resources.enable && pCfg.exporter.enable) {
        paperless-exporter.serviceConfig = {
          Slice = "system-paperless.slice";
          MemoryHigh = "768M";
          MemoryMax = "1536M";
        };
      })
      (mkIf (pCfg.resources.enable && pCfg.officeSupport.enable) {
        tika.serviceConfig = {
          Slice = "system-paperless.slice";
          MemoryHigh = "512M";
          MemoryMax = "1G";
          Restart = "on-failure";
          RestartSec = "10s";
        };
        gotenberg.serviceConfig = {
          Slice = "system-paperless.slice";
          MemoryHigh = "512M";
          MemoryMax = "1G";
          Restart = "on-failure";
          RestartSec = "10s";
        };
      })
    ];

    server.backup = {
      paths = [(toString pCfg.mediaDir)] ++ lib.optional pCfg.exporter.enable (toString pCfg.exporter.directory);
      postgresql = pl.usePostgres;
    };

    server.services.paperless = {
      name = "Paperless-ngx";
      port = pCfg.port;
      subdomain = pCfg.subdomain;
      aliases = pCfg.aliases or ["docs"];
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 70;
        category = "Dokumente & Archiv";
        desc = "Revisionsnahes Dokumentenarchiv mit automatischer OCR-Texterkennung, Tika-Konvertierung und Volltextsuche.";
        color = "#107c41";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/><polyline points="10 9 9 9 8 9"/></svg>'';
      };
      monitors = [
        {
          name = "Paperless-ngx";
          type = "http";
          path = "/";
          group = "Server & Cloud";
          order = 110;
        }
      ];
      check = {
        enable = pCfg.cli.enable;
        order = 90;
        label = "paperless check";
        command = ["paperless-ctl" "check"];
      };
      health = {
        units = lib.optionals pCfg.watchdog.enable (
          [
            "paperless-web.service"
            "paperless-scheduler.service"
            "paperless-task-queue.service"
            "paperless-consumer.service"
            "redis-paperless.service"
          ]
          ++ lib.optionals pCfg.officeSupport.enable ["tika.service" "gotenberg.service"]
        );
        notifyUnits =
          ["paperless-secret-key.service"]
          ++ lib.optional pCfg.exporter.enable "paperless-exporter.service";
        dependsOn = lib.optional (pl.usePostgres && (cfg.postgresql.enable or false)) "postgresql";
        inherit (pCfg.watchdog) failureThreshold startGraceSec;
        notifyBin = pl.notifyBin;
        probes =
          [
            {
              name = "Web UI";
              url = "${pl.commonEnv.PAPERLESS_LOCAL_URL}/";
              followRedirects = false;
              expectStatus = [200 302];
              unit = "paperless-web.service";
            }
          ]
          ++ lib.optionals pCfg.officeSupport.enable [
            {
              name = "Apache Tika";
              url = "http://127.0.0.1:${toString pCfg.officeSupport.tikaPort}/tika";
              expectStatus = [200];
              unit = "tika.service";
            }
            {
              name = "Gotenberg";
              url = "http://127.0.0.1:${toString pCfg.officeSupport.gotenbergPort}/health";
              expectStatus = [200];
              unit = "gotenberg.service";
            }
          ];
      };
    };
  };
}
