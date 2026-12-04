{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkMerge;
  cfg = config.server;
  cCfg = cfg.caddy;
  cd = import ./_lib.nix {inherit config lib pkgs;};
  inherit (import ../_lib.nix) mkResourceServiceConfig;
  dashboardEnabled = cfg.dashboard.enable or false;

  plainSubdomainDomains =
    [
      cd.hostName
      "${cd.hostName}.local"
    ]
    ++ lib.optional (cd.tailscaleFqdn != null) cd.tailscaleFqdn;

  mkPlainSubdomainVhost = s: let
    allSubNames = lib.unique ([s.subdomain] ++ (s.aliases or []));
    hostsList = lib.flatten (map (sub: map (d: cd.mkHttpHost "${sub}.${d}") plainSubdomainDomains) allSubNames);
    vhostKey = lib.concatStringsSep ", " hostsList;
  in {
    "${vhostKey}" = {
      logFormat = lib.mkForce (cd.mkLogFormat s.subdomain);
      extraConfig = cd.mkProxyExtraConfig {
        inherit (s) port;
        isHttps = false;
      };
    };
  };

  plainSubdomainVhosts = lib.foldl' lib.mergeAttrs {} (map mkPlainSubdomainVhost cd.proxyServices);

  plainDashboardVhost = let
    dashboardHostsList = lib.unique (
      [
        (cd.mkHttpHost "localhost")
        (cd.mkHttpHost "127.0.0.1")
        (cd.mkHttpHost cd.hostName)
        (cd.mkHttpHost "${cd.hostName}.local")
      ]
      ++ map cd.mkHttpHost cCfg.extraLocalHosts
      ++ lib.optional ((cfg.adguard.lanIp or null) != null) (cd.mkHttpHost cfg.adguard.lanIp)
      ++ lib.optional ((cfg.adguard.tailscaleIp or null) != null) (cd.mkHttpHost cfg.adguard.tailscaleIp)
    );
    vhostKey = lib.concatStringsSep ", " dashboardHostsList;
  in {
    "${vhostKey}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "dashboard");
      extraConfig = cd.mkDashboardExtraConfig {isHttps = false;};
    };
  };

  tailscaleHttpsVhost = mkIf (cd.tailscaleFqdn != null) {
    "https://${cd.tailscaleFqdn}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "dashboard-tailscale");
      extraConfig = cd.mkDashboardExtraConfig {
        tlsLine = ''
          tls {
            get_certificate tailscale
          }'';
        isHttps = true;
      };
    };
  };

  tailscaleHttpRedirectVhost = mkIf (cd.tailscaleFqdn != null) {
    "http://${cd.tailscaleFqdn}${cd.portSuffix}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "tailscale-http-redir");
      extraConfig = ''
        redir https://${cd.tailscaleFqdn}{uri} permanent
      '';
    };
  };

  customDomainHttpsVhost = mkIf (cd.customDomain != null) {
    "https://${cd.customDomain}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "dashboard-https");
      extraConfig = cd.mkDashboardExtraConfig {
        tlsLine = "tls /var/lib/acme/${cd.customDomain}/cert.pem /var/lib/acme/${cd.customDomain}/key.pem";
        isHttps = true;
      };
    };
  };

  customDomainHttpRedirectVhost = mkIf (cd.customDomain != null) {
    "http://${cd.customDomain}${cd.portSuffix}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "dashboard-http-redir");
      extraConfig = ''
        redir https://${cd.customDomain}{uri} permanent
      '';
    };
  };

  arrDomainHttpsVhost = mkIf (cd.customDomain != null && cd.arrDomain != null && cd.arrDomain != cd.customDomain) {
    "https://${cd.arrDomain}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "arr-domain-https");
      extraConfig = ''
        tls /var/lib/acme/${cd.arrDomain}/cert.pem /var/lib/acme/${cd.arrDomain}/key.pem
        redir https://${cd.customDomain}{uri} permanent
      '';
    };
    "http://${cd.arrDomain}${cd.portSuffix}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "arr-domain-http-redir");
      extraConfig = ''
        redir https://${cd.arrDomain}{uri} permanent
      '';
    };
  };

  mkCustomDomainSubVhost = s: let
    targetDomain =
      if (s.domain or null) != null
      then s.domain
      else cd.customDomain;
    allSubNames = lib.unique ([s.subdomain] ++ (s.aliases or []));
    httpsHosts = map (sub: "https://${sub}.${targetDomain}") allSubNames;
    httpHosts = map (sub: "http://${sub}.${targetDomain}${cd.portSuffix}") allSubNames;
    httpsKey = lib.concatStringsSep ", " httpsHosts;
    httpKey = lib.concatStringsSep ", " httpHosts;
  in {
    "${httpsKey}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "${s.subdomain}-https");
      extraConfig = cd.mkProxyExtraConfig {
        inherit (s) port;
        tlsLine = "tls /var/lib/acme/${targetDomain}/cert.pem /var/lib/acme/${targetDomain}/key.pem";
        isHttps = true;
      };
    };
    "${httpKey}" = {
      logFormat = lib.mkForce (cd.mkLogFormat "${s.subdomain}-http-redir");
      extraConfig = ''
        redir https://${lib.head allSubNames}.${targetDomain}{uri} permanent
      '';
    };
  };

  customDomainSubdomainVhosts = mkIf (cd.customDomain != null) (
    lib.foldl' lib.mergeAttrs {} (map mkCustomDomainSubVhost cd.proxyServices)
  );

  caddyCheck = mkIf cCfg.cli.enable {
    enable = true;
    order = 140;
    label = "caddy check";
    command = ["caddy-ctl" "check"];
  };
in {
  config = mkIf (cfg.enable && cCfg.enable) {
    assertions = [
      {
        assertion = cd.customDomain == null || (cCfg.acmeEmail != null && cCfg.acmeEmail != "");
        message = "server.caddy: 'acmeEmail' must be configured when 'server.domain' is set.";
      }
      {
        assertion = cd.customDomain == null || cCfg.acme.environmentFile != null;
        message = "server.caddy: 'acme.environmentFile' (or sops.secrets.namecom_env) must be configured when 'server.domain' is set.";
      }
    ];

    server.firewall.rules.caddy = mkIf cCfg.openFirewall {
      tcp = [cCfg.httpPort 443];
      # HTTP/3 runs over QUIC
      udp = lib.optional (builtins.elem "h3" cCfg.protocols) 443;
    };

    # ACME automated wildcard certificate generation via DNS-01 API
    security.acme = mkIf (cd.customDomain != null) {
      acceptTerms = true;
      defaults.email = cCfg.acmeEmail;
      certs = lib.genAttrs cd.acmeDomains (certDomain: {
        domain = certDomain;
        extraDomainNames = ["*.${certDomain}"];
        dnsProvider = cCfg.acme.dnsProvider;
        dnsResolver = cCfg.acme.dnsResolver;
        environmentFile = cCfg.acme.environmentFile;
        group = "caddy";
        reloadServices = ["caddy.service"];
      });
    };

    sops.secrets.namecom_env = mkIf (cd.customDomain != null && cCfg.acme.manageSecret) {
      owner = "acme";
      group = "acme";
      mode = "0400";
    };

    services.tailscale.permitCertUid = mkIf cd.tsEnabled (lib.mkDefault "caddy");
    users.users.caddy.extraGroups = lib.optional (cd.customDomain != null) "acme";

    services.caddy = {
      enable = true;
      logFormat = ''
        level ${cCfg.logging.level}
      '';
      globalConfig = ''
        auto_https off
        servers {
          protocols ${lib.concatStringsSep " " cCfg.protocols}
          timeouts {
            read_header ${cCfg.timeouts.readHeader}
            idle ${cCfg.timeouts.idle}
          }
          trusted_proxies static private_ranges
        }
      '';
      virtualHosts = mkMerge [
        plainDashboardVhost
        tailscaleHttpsVhost
        tailscaleHttpRedirectVhost
        customDomainHttpsVhost
        customDomainHttpRedirectVhost
        arrDomainHttpsVhost
        plainSubdomainVhosts
        customDomainSubdomainVhosts
      ];
    };

    systemd.services = lib.mkMerge [
      {
        caddy = {
          after =
            (lib.optional cd.tsEnabled "tailscaled.service")
            ++ map (d: "acme-${d}.service") cd.acmeDomains;
          wants =
            (lib.optional cd.tsEnabled "tailscaled.service")
            ++ map (d: "acme-${d}.service") cd.acmeDomains;
          # mkResourceServiceConfig returns mkIf; merge instead of `//` (which would
          # silently attach the attribute to the mkIf wrapper and drop it)
          serviceConfig = lib.mkMerge [
            (mkResourceServiceConfig lib cCfg.resources)
            (mkIf cCfg.resources.enable {
              LimitNOFILE = cCfg.resources.limitNoFile;
            })
          ];
        };
      }
    ];

    server.checks.caddy = caddyCheck;

    # Liveness supervision: Admin API plus the local listener answering the
    # dashboard vhost (200 with dashboard, Caddy's own 404 responder without).
    server.services.caddy = {
      name = "Caddy";
      port = cCfg.httpPort;
      health = {
        units = lib.optional cCfg.watchdog.enable "caddy.service";
        inherit (cCfg.watchdog) failureThreshold startGraceSec;
        # Renewals run in acme-order-renew-<cert>; acme-<cert> covers initial issuance
        notifyUnits = lib.concatMap (d: ["acme-${d}.service" "acme-order-renew-${d}.service"]) cd.acmeDomains;
        notifyBin = cd.notifyBin;
        probes = [
          {
            name = "Admin API";
            url = "http://127.0.0.1:2019/config/";
            expectStatus = [200];
          }
          {
            name = "HTTP listener";
            url = "http://127.0.0.1${cd.portSuffix}/";
            followRedirects = false;
            expectStatus =
              if dashboardEnabled
              then [200]
              else [404];
          }
        ];
      };
    };
  };
}
