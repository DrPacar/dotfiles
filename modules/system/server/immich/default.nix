{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf optionals;
  inherit (import ../_lib.nix) mkHardenedServiceConfig;
  cfg = config.server;
  iCfg = cfg.immich;
  im = import ./_lib.nix {inherit config lib pkgs;};

  bootstrapScript = pkgs.writeShellApplication {
    name = "immich-bootstrap";
    runtimeInputs = with pkgs; [
      curl
      jq
      coreutils
    ];
    runtimeEnv =
      im.commonEnv
      // {
        IMMICH_ADMIN_NAME = iCfg.admin.name;
      }
      // lib.optionalAttrs (iCfg.admin.email != null) {
        IMMICH_ADMIN_EMAIL = iCfg.admin.email;
      };
    text = builtins.readFile ./scripts/bootstrap.sh;
  };
in {
  config = mkIf (cfg.enable && iCfg.enable) {
    assertions = [
      {
        assertion = !(lib.hasPrefix builtins.storeDir (toString iCfg.mediaLocation));
        message = "server.immich: 'mediaLocation' must not point inside the Nix store.";
      }
      {
        assertion = !iCfg.machineLearning.enable || iCfg.port != iCfg.machineLearning.port;
        message = "server.immich: 'port' and 'machineLearning.port' must use distinct TCP ports.";
      }
      {
        assertion = !iCfg.hardwareAcceleration || iCfg.accelBackend == "disabled" || (iCfg.accelerationDevice != null && iCfg.accelerationDevice != "");
        message = "server.immich: 'accelerationDevice' must be set when hardwareAcceleration is enabled.";
      }
      {
        assertion = !iCfg.admin.enable || ((iCfg.admin.email != null && iCfg.admin.email != "") != (iCfg.admin.emailFile != null));
        message = "server.immich: specify exactly one of 'admin.email' or 'admin.emailFile' when admin provisioning is enabled.";
      }
      {
        assertion = !iCfg.admin.enable || iCfg.admin.emailFile == null || !(lib.hasPrefix builtins.storeDir (toString iCfg.admin.emailFile));
        message = "server.immich: 'admin.emailFile' must not point inside the Nix store.";
      }
      {
        assertion = !iCfg.admin.enable || (iCfg.admin.passwordFile != null && !(lib.hasPrefix builtins.storeDir (toString iCfg.admin.passwordFile)));
        message = "server.immich: 'admin.passwordFile' must be set and must not point inside the Nix store.";
      }
    ];

    # Ensure Intel VA-API / QuickSync userspace drivers are present independently of Jellyfin
    hardware.graphics = mkIf (im.hwAccelActive && (iCfg.accelBackend == "vaapi" || iCfg.accelBackend == "qsv")) {
      enable = true;
      extraPackages =
        [pkgs.intel-media-driver]
        ++ optionals (iCfg.accelBackend == "qsv") [pkgs.vpl-gpu-rt];
    };

    services.immich = {
      enable = true;
      host = "127.0.0.1";
      port = iCfg.port;
      mediaLocation = iCfg.mediaLocation;

      accelerationDevices = optionals im.hwAccelActive [
        iCfg.accelerationDevice
      ];

      machine-learning = {
        enable = iCfg.machineLearning.enable;
        environment = {
          IMMICH_PORT = lib.mkForce (toString iCfg.machineLearning.port);
          MACHINE_LEARNING_WORKERS = lib.mkForce (toString iCfg.machineLearning.workers);
          MACHINE_LEARNING_WORKER_TIMEOUT = lib.mkForce (toString iCfg.machineLearning.workerTimeout);
          MACHINE_LEARNING_MODEL_TTL = toString iCfg.machineLearning.modelTtl;
          MACHINE_LEARNING_REQUEST_THREADS = toString iCfg.machineLearning.requestThreads;
          MACHINE_LEARNING_MODEL_INTRA_OP_THREADS = toString iCfg.machineLearning.requestThreads;
        };
      };

      settings =
        lib.recursiveUpdate {
          newVersionCheck.enabled = false;
          server.externalDomain = im.externalUrl;

          ffmpeg = {
            accel =
              if im.hwAccelActive
              then iCfg.accelBackend
              else "disabled";
            accelDecode = im.hwAccelActive;
            preferredHwDevice =
              if im.hwAccelActive
              then iCfg.accelerationDevice
              else "auto";
            transcode = iCfg.transcoding.policy;
            targetVideoCodec = iCfg.transcoding.targetVideoCodec;
            acceptedVideoCodecs = iCfg.transcoding.acceptedVideoCodecs;
            targetAudioCodec = iCfg.transcoding.targetAudioCodec;
            acceptedAudioCodecs = iCfg.transcoding.acceptedAudioCodecs;
            acceptedContainers = iCfg.transcoding.acceptedContainers;
            targetResolution = iCfg.transcoding.targetResolution;
            crf = iCfg.transcoding.crf;
            tonemap = iCfg.transcoding.tonemap;
          };

          storageTemplate = {
            enabled = iCfg.storageTemplate.enable;
            hashVerificationEnabled = iCfg.storageTemplate.hashVerificationEnabled;
            template = iCfg.storageTemplate.template;
          };

          image = {
            thumbnail = {
              format = iCfg.image.thumbnailFormat;
              size = iCfg.image.thumbnailSize;
              quality = iCfg.image.thumbnailQuality;
            };
            preview = {
              format = iCfg.image.previewFormat;
              size = iCfg.image.previewSize;
              quality = iCfg.image.previewQuality;
            };
            colorspace = iCfg.image.colorspace;
          };

          job = {
            thumbnailGeneration.concurrency = iCfg.jobs.thumbnailGeneration;
            metadataExtraction.concurrency = iCfg.jobs.metadataExtraction;
            videoConversion.concurrency = iCfg.jobs.videoConversion;
            faceDetection.concurrency = iCfg.jobs.faceDetection;
            smartSearch.concurrency = iCfg.jobs.smartSearch;
            ocr.concurrency = iCfg.jobs.ocr;
            backgroundTask.concurrency = iCfg.jobs.backgroundTask;
          };

          machineLearning = {
            enabled = iCfg.machineLearning.enable;
            urls = [im.mlUrl];
            clip.modelName = iCfg.machineLearning.clipModel;
            facialRecognition.modelName = iCfg.machineLearning.facialModel;
          };

          backup.database = {
            enabled = iCfg.backup.databaseEnabled;
            cronExpression = iCfg.backup.cronExpression;
            keepLastAmount = iCfg.backup.keepLastAmount;
          };

          nightlyTasks.startTime = iCfg.nightlyTasksStartTime;
          trash = {
            enabled = true;
            days = iCfg.trashDays;
          };
        }
        iCfg.extraSettings;
    };

    users.users.immich.extraGroups = optionals im.hwAccelActive [
      "video"
      "render"
    ];

    systemd.tmpfiles.rules = mkIf (iCfg.mediaLocation != "/var/lib/immich") [
      "d ${iCfg.mediaLocation} 0750 immich immich -"
    ];

    systemd.slices.system-immich = mkIf iCfg.resources.enable {
      sliceConfig = {
        CPUWeight = iCfg.resources.cpuWeight;
        IOWeight = iCfg.resources.ioWeight;
        MemoryHigh = iCfg.resources.memoryHigh;
        MemoryMax = iCfg.resources.memoryMax;
      };
    };

    systemd.services = lib.mkMerge [
      (mkIf iCfg.resources.enable {
        immich-server.serviceConfig = {
          MemoryHigh = "1536M";
          MemoryMax = "2560M";
        };
        redis-immich.serviceConfig = {
          Slice = "system-immich.slice";
          MemoryHigh = "256M";
          MemoryMax = "512M";
          Restart = "on-failure";
          RestartSec = "5s";
        };
      })
      (mkIf (iCfg.resources.enable && iCfg.machineLearning.enable) {
        immich-machine-learning.serviceConfig = {
          MemoryHigh = "1536M";
          MemoryMax = "2560M";
        };
      })
      (mkIf iCfg.admin.enable {
        immich-bootstrap = {
          description = "Provision initial Immich admin user if uninitialized";
          after = ["immich-server.service"];
          wants = ["immich-server.service"];
          wantedBy = ["multi-user.target"];
          serviceConfig =
            {
              Type = "oneshot";
              RemainAfterExit = true;
              DynamicUser = true;
              LoadCredential =
                ["admin_password:${toString iCfg.admin.passwordFile}"]
                ++ optionals (iCfg.admin.emailFile != null) ["admin_email:${toString iCfg.admin.emailFile}"];
              ExecStart = "${bootstrapScript}/bin/immich-bootstrap";
            }
            // mkHardenedServiceConfig {
              inherit lib;
              capabilities = [];
            };
        };
      })
    ];

    server.storagePaths = [(toString iCfg.mediaLocation)];

    server.backup = let
      media = toString iCfg.mediaLocation;
    in {
      paths = [media];
      exclude = map (d: "${media}/${d}") ["thumbs" "encoded-video" "backups"];
      postgresql = config.services.immich.database.enable or false;
    };

    server.services.immich = {
      name = "Immich";
      port = iCfg.port;
      subdomain = iCfg.subdomain;
      aliases = iCfg.aliases or ["photos"];
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 60;
        category = "Fotos & Medien";
        desc = "KI-gestützte Foto- & Videomediathek mit Hardware-Transcoding, Gesichtserkennung und mobilem Auto-Backup.";
        color = "#4285F4";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"/><circle cx="8.5" cy="8.5" r="1.5"/><polyline points="21 15 16 10 5 21"/></svg>'';
      };
      monitors = [
        {
          name = "Immich";
          type = "http";
          path = "/api/server/ping";
          group = "Server & Cloud";
          order = 100;
        }
      ];
      check = {
        enable = iCfg.cli.enable;
        order = 100;
        label = "immich check";
        command = ["immich-ctl" "check"];
      };
      health = {
        units = lib.optionals iCfg.watchdog.enable (
          ["immich-server.service" "redis-immich.service"]
          ++ optionals iCfg.machineLearning.enable ["immich-machine-learning.service"]
        );
        notifyUnits = optionals iCfg.admin.enable ["immich-bootstrap.service"];
        dependsOn = optionals (config.services.immich.database.enable or false && cfg.postgresql.enable or false) ["postgresql"];
        inherit (iCfg.watchdog) failureThreshold startGraceSec;
        notifyBin = im.notifyBin;
        probes =
          [
            {
              name = "Server API";
              url = "${im.commonEnv.IMMICH_LOCAL_URL}/api/server/ping";
              expectBody = "pong";
              unit = "immich-server.service";
            }
          ]
          ++ optionals iCfg.machineLearning.enable [
            {
              name = "Machine learning";
              url = "${im.mlUrl}/ping";
              expectBody = "pong";
              unit = "immich-machine-learning.service";
            }
          ];
      };
    };
  };
}
