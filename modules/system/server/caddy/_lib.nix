# Shared derived configuration, virtual host builders, security headers, and notification helper for server.caddy.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  cCfg = cfg.caddy;
  arrCfg = config.server.arr or {};
  dashboardEnabled = cfg.dashboard.enable or false;
  inherit (import ../_lib.nix) mkNotifyBin getProxyServices getDashboardServices;

  hostName = config.networking.hostName;
  tsEnabled = cfg.tailscale.enable or false;
  tailscaleFqdn =
    if tsEnabled && cfg.tailscaleDomain != null
    then "${hostName}.${cfg.tailscaleDomain}"
    else null;

  customDomain = cfg.domain;
  arrDomain =
    if (arrCfg.enable or false)
    then (arrCfg.domain or null)
    else null;

  portSuffix =
    if cCfg.httpPort == 80
    then ""
    else ":${toString cCfg.httpPort}";

  mkHttpHost = host: "http://${host}${portSuffix}";

  proxyServices = getProxyServices {inherit lib config;};
  servicesList = getDashboardServices {inherit lib config;};

  dashboardWeb =
    if dashboardEnabled
    then
      import ../dashboard/_html.nix {
        inherit pkgs lib config hostName servicesList;
      }
    else null;

  mkLogFormat = fileName: ''
    output file /var/log/caddy/${fileName}.log {
      roll_size ${cCfg.logging.rollSize}
      roll_keep ${toString cCfg.logging.rollKeep}
      roll_keep_for ${cCfg.logging.rollKeepFor}
    }
  '';

  encodeBlock = lib.optionalString cCfg.compression "encode zstd gzip";

  mkSecurityHeaderBlock = isHttps:
    lib.optionalString cCfg.securityHeaders (
      ''
        header {
          -Server
          ?X-Content-Type-Options "nosniff"
          ?Referrer-Policy "strict-origin-when-cross-origin"''
      + lib.optionalString isHttps ''

        ?Strict-Transport-Security "max-age=31536000; includeSubDomains"''
      + ''

        }''
    );

  mkDashboardExtraConfig = {
    tlsLine ? "",
    isHttps ? false,
  }:
    lib.concatStringsSep "\n" (
      lib.filter (s: s != "") [
        tlsLine
        encodeBlock
        (mkSecurityHeaderBlock isHttps)
        (
          if dashboardEnabled
          then ''
            handle /api/* {
              reverse_proxy 127.0.0.1:${toString (cfg.dashboard.apiPort or 9095)}
            }
            handle {
              root * ${dashboardWeb}
              header Cache-Control "public, max-age=300"
              file_server
            }''
          else ''
            respond "Dashboard disabled" 404''
        )
      ]
    );

  mkProxyExtraConfig = {
    port,
    tlsLine ? "",
    isHttps ? false,
  }:
    lib.concatStringsSep "\n" (
      lib.filter (s: s != "") [
        tlsLine
        encodeBlock
        (mkSecurityHeaderBlock isHttps)
        ''
          reverse_proxy 127.0.0.1:${toString port} {
            header_up Host {host}
            header_up X-Real-IP {remote_host}
            flush_interval -1
          }''
      ]
    );

  extraProxyDomains = lib.unique (lib.filter (d: d != null && d != customDomain) (map (s: s.domain) proxyServices));

  acmeDomains = lib.optionals (customDomain != null) (
    lib.unique ([customDomain] ++ extraProxyDomains ++ lib.optional (arrDomain != null) arrDomain)
  );

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (cCfg.notifications) enable handler;
    name = "caddy-notify";
    title = "Caddy";
  };

  commonEnv = {
    CADDY_ADMIN_URL = "http://127.0.0.1:2019";
    CADDY_LOCAL_URL = "http://127.0.0.1${portSuffix}";
    CADDY_EXTERNAL_URL =
      if customDomain != null
      then "https://${customDomain}"
      else if tailscaleFqdn != null
      then "https://${tailscaleFqdn}"
      else "http://127.0.0.1${portSuffix}";
    CADDY_CERT_DOMAINS = lib.concatStringsSep ":" acmeDomains;
  };
in {
  inherit
    hostName
    tsEnabled
    tailscaleFqdn
    customDomain
    arrDomain
    portSuffix
    mkHttpHost
    proxyServices
    mkLogFormat
    mkDashboardExtraConfig
    mkProxyExtraConfig
    acmeDomains
    notifyBin
    commonEnv
    ;
}
