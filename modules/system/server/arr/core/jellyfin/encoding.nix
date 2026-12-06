{
  config,
  pkgs,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  enc = cfg.jellyfin.encoding;

  jellyfinFfmpegWrapped = pkgs.symlinkJoin {
    name = "jellyfin-ffmpeg-wrapped";
    paths = [
      (pkgs.writeShellScriptBin "ffmpeg" ''
        args=("$@")
        for ((i=0; i<''${#args[@]}; i++)); do
          if [ "''${args[i]}" = "-hls_time" ]; then
            ((i++))
            args[i]="${toString cfg.jellyfin.hlsSegmentDuration}"
          fi
        done
        exec ${pkgs.jellyfin-ffmpeg}/bin/ffmpeg "''${args[@]}"
      '')
      pkgs.jellyfin-ffmpeg
    ];
  };
in {
  config = mkIf (cfg.enable && cfg.jellyfin.enable) {
    nixflix.jellyfin.encoding = {
      transcodingTempPath = cfg.jellyfin.transcodingTempPath;
      encoderAppPathDisplay = "${jellyfinFfmpegWrapped}/bin/ffmpeg";

      enableHardwareEncoding = cfg.jellyfin.hardwareAcceleration != "none";
      hardwareAccelerationType = cfg.jellyfin.hardwareAcceleration;
      vaapiDevice = cfg.jellyfin.device;
      qsvDevice = cfg.jellyfin.device;

      inherit (enc) allowHevcEncoding;
      inherit (enc) allowAv1Encoding;

      inherit (enc) hardwareDecodingCodecs;
      inherit (enc) enableDecodingColorDepth10Hevc;
      inherit (enc) enableDecodingColorDepth10Vp9;

      enableIntelLowPowerH264HwEncoder = enc.enableLowPowerH264Encoder;
      enableIntelLowPowerHevcHwEncoder = enc.enableLowPowerHevcEncoder;

      inherit (enc) enableTonemapping;
      inherit (enc) enableVppTonemapping;

      inherit (enc) enableThrottling;
      inherit (enc) throttleDelaySeconds;
      inherit (enc) enableSegmentDeletion;
      inherit (enc) segmentKeepSeconds;
      inherit (enc) maxMuxingQueueSize;
      inherit (enc) h264Crf;
      inherit (enc) h265Crf;
      inherit (enc) encoderPreset;

      inherit (enc) encodingThreadCount;
    };
  };
}
