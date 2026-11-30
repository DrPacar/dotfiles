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

  watchdogScript = pkgs.writeShellApplication {
    name = "paperless-watchdog";
    runtimeInputs = with pkgs; [
      systemd
      curl
      coreutils
    ];
    runtimeEnv =
      pl.commonEnv
      // {
        FAILURE_THRESHOLD = toString pCfg.watchdog.failureThreshold;
        NOTIFY_BIN = pl.notifyBin;
      };
    text = builtins.readFile ./scripts/watchdog.sh;
  };
in {
  config = mkIf (cfg.enable && pCfg.enable) {
    nixpkgs.overlays = [
      (_final: prev: {
        paperless-ngx =
          (prev.paperless-ngx.override {
            extraPythonPackageOverrides = _pyFinal: pyPrev:
              optionalAttrs (
                lib.versionAtLeast (prev.gotenberg.version or "0") "9"
                && lib.versionOlder (pyPrev.gotenberg-client.version or "0") "2.0"
              ) {
                # Gotenberg 9 replaced the 'pdfa' form field with 'stages' remediate ops
                # and moved /forms/pdfengines/merge -> /forms/pdf/merge (or /forms/pdf/pipe with stages).
                gotenberg-client = pyPrev.gotenberg-client.overridePythonAttrs (old: {
                  postPatch =
                    (old.postPatch or "")
                    + ''
                                        substituteInPlace gotenberg_client/options.py \
                                          --replace-fail '        return {"pdfa": format_name}' '        return {"stages": json.dumps([{"op": "remediate", "profile": format_name}])}'
                                        substituteInPlace gotenberg_client/_merge/routes.py \
                                          --replace-fail '    ENDPOINT_URL: Final[str] = "/forms/pdfengines/merge"' '    ENDPOINT_URL: Final[str] = "/forms/pdf/merge"

                      def reset(self) -> None:
                          super().reset()
                          self._route_url = self.ENDPOINT_URL

                      def pdf_format(self, pdf_format: PdfAFormat) -> Self:
                          super().pdf_format(pdf_format)
                          if "stages" in self._form_data:
                              stages = json.loads(self._form_data["stages"])
                              if not any(stage.get("op") == "merge" for stage in stages):
                                  stages.insert(0, {"op": "merge"})
                              self._form_data["stages"] = json.dumps(stages)
                              self._route_url = "/forms/pdf/pipe"
                          return self'
                    '';
                });
              };
          }).overrideAttrs (old: {
            pythonRelaxDeps = (old.pythonRelaxDeps or []) ++ ["torch"];
          });
      })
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
          PAPERLESS_TIME_ZONE = config.time.timeZone or "Europe/Vienna";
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
      (mkIf pCfg.watchdog.enable {
        paperless-watchdog = {
          description = "Health check and auto-recovery for Paperless-ngx";
          serviceConfig = {
            Type = "oneshot";
            RuntimeDirectory = "paperless-watchdog";
            RuntimeDirectoryPreserve = "yes";
            ExecStart = "${watchdogScript}/bin/paperless-watchdog";
          };
        };
      })
    ];

    systemd.timers.paperless-watchdog = mkIf pCfg.watchdog.enable {
      description = "Timer for Paperless-ngx health check";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "2m";
        OnUnitActiveSec = pCfg.watchdog.interval;
        RandomizedDelaySec = "10s";
      };
    };
  };
}
