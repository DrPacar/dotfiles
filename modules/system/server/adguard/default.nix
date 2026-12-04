{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkDefault mkIf optional optionals;

  # Locally answered name probed by server-supervisor: exercises AdGuard's DNS
  # engine without depending on upstream resolvers (no restarts on ISP outages).
  healthProbeDomain = "supervisor-probe.adguard.internal";
  cfg = config.server;
  adg = import ./_lib.nix {inherit config lib pkgs;};

  mkRulePrefix = includeSubdomains: domain:
    if includeSubdomains
    then "||${domain}^"
    else "|${domain}^";

  # Shared helper producing AdGuard filtering/user_rules entries for a rewrite record
  mkSplitUserRules = {
    domain,
    lanAnswer ? null,
    tailscaleAnswer ? null,
    includeSubdomains ? true,
  }: let
    prefix = mkRulePrefix includeSubdomains domain;
  in
    optionals (tailscaleAnswer != null) [
      "${prefix}$dnsrewrite=NOERROR;A;${tailscaleAnswer},client=${cfg.adguard.tailscaleSubnet}|fd7a:115c:a1e0::/48"
    ]
    ++ optionals (lanAnswer != null) [
      "${prefix}$dnsrewrite=NOERROR;A;${lanAnswer},client=${cfg.adguard.lanSubnet}"
      "${prefix}$dnsrewrite=NOERROR;A;${lanAnswer},client=127.0.0.1|::1"
    ];

  autoSplitDomains = optionals (cfg.domain != null) (
    [cfg.domain]
    ++ optionals (adg.arrDomain != null && !lib.hasSuffix ".${cfg.domain}" adg.arrDomain && adg.arrDomain != cfg.domain) [adg.arrDomain]
  );

  uniformRewrites =
    lib.concatMap (
      r:
        if r.answer != null
        then
          [
            {
              inherit (r) domain answer;
              enabled = true;
            }
          ]
          ++ lib.optional r.includeSubdomains {
            domain = "*.${r.domain}";
            inherit (r) answer;
            enabled = true;
          }
        else []
    )
    cfg.adguard.rewrites;

  singleIpFallback =
    if cfg.adguard.tailscaleIp == null && cfg.adguard.lanIp != null
    then cfg.adguard.lanIp
    else if cfg.adguard.lanIp == null && cfg.adguard.tailscaleIp != null
    then cfg.adguard.tailscaleIp
    else null;

  autoSingleRewrites = optionals (singleIpFallback != null && cfg.domain != null) (
    [
      {
        domain = "*.${cfg.domain}";
        answer = singleIpFallback;
        enabled = true;
      }
      {
        domain = cfg.domain;
        answer = singleIpFallback;
        enabled = true;
      }
    ]
    ++ optionals (adg.arrDomain != null && adg.arrDomain != cfg.domain) [
      {
        domain = "*.${adg.arrDomain}";
        answer = singleIpFallback;
        enabled = true;
      }
      {
        domain = adg.arrDomain;
        answer = singleIpFallback;
        enabled = true;
      }
    ]
  );

  customSplitUserRules =
    lib.concatMap (
      r:
        if r.answer == null
        then
          mkSplitUserRules {
            inherit (r) domain lanAnswer tailscaleAnswer includeSubdomains;
          }
        else []
    )
    cfg.adguard.rewrites;

  rewriteAssertions =
    map (r: let
      hasUniform = r.answer != null;
      hasSplit = r.lanAnswer != null || r.tailscaleAnswer != null;
    in {
      assertion = (hasUniform != hasSplit) && (hasUniform || hasSplit);
      message = "server.adguard.rewrites (${r.domain}): specify either 'answer' OR at least one of 'lanAnswer' / 'tailscaleAnswer' (not both).";
    })
    cfg.adguard.rewrites;

  pythonWithBcrypt = pkgs.python3.withPackages (ps: [
    ps.bcrypt
    ps.pyyaml
  ]);

  # Runs as ExecStartPre inside adguardhome.service (DynamicUser sandbox), after the
  # upstream settings merge; the password arrives via LoadCredential, so no root
  # helper ever touches the state directory.
  syncAdminScript = pkgs.writeShellApplication {
    name = "adguardhome-admin-sync";
    runtimeInputs = [pythonWithBcrypt];
    text = ''
      exec python3 ${./scripts/sync-admin.py} \
        --config "$STATE_DIRECTORY/AdGuardHome.yaml" \
        --secret "$CREDENTIALS_DIRECTORY/admin-password" \
        --username "${cfg.adguard.adminUser}"
    '';
  };
in {
  # Automatically ignore router DHCP DNS on the AdGuard host so the server never
  # loops host lookups back to its own LAN IP via DHCP.
  options.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (netArgs: let
        dhcpMode = netArgs.config.networkConfig.DHCP or "no";
        hasDhcp = dhcpMode != "no" && dhcpMode != null && dhcpMode != false;
        isUnmanaged = netArgs.config.linkConfig.Unmanaged or false;
      in {
        config = mkIf (cfg.enable && cfg.adguard.enable && !isUnmanaged && hasDhcp) {
          dhcpV4Config.UseDNS = mkDefault false;
          dhcpV6Config.UseDNS = mkDefault false;
        };
      })
    );
  };

  config = mkIf (cfg.enable && cfg.adguard.enable) {
    # -------------------------------------------------------------------------
    # Configuration Sanity Assertions
    # -------------------------------------------------------------------------
    assertions =
      [
        {
          assertion = cfg.adguard.passwordSecret != null;
          message = "server.adguard: 'passwordSecret' (or sops.secrets.services_password) must be configured.";
        }
        {
          assertion = !cfg.adguard.bypassSystemVpn || !adg.systemVpnEnabled || adg.systemVpnBypassActive;
          message = "server.adguard: 'bypassSystemVpn = true' requires 'networking.systemVPN.bypass.enable = true'.";
        }
      ]
      ++ rewriteAssertions;

    sops.secrets.services_password = mkIf cfg.adguard.manageSecret {
      restartUnits = ["adguardhome.service"];
    };

    # Use local AdGuardHome resolver as primary host nameserver so direct /etc/resolv.conf
    # readers also get split-DNS rewrites and ad-blocking ahead of VPN DNS fallbacks.
    networking.nameservers = mkDefault ["127.0.0.1"];

    # DNS (TCP & UDP 53) for LAN and Tailscale clients, scoped by server.firewall
    server.firewall.rules.adguard-dns = mkIf cfg.adguard.openFirewall {
      tcp = [53];
      udp = [53];
    };

    # Disable systemd-resolved DNSStubListener on 127.0.0.53:53 so AdGuard can bind 0.0.0.0:53
    services.resolved.settings = {
      Resolve = {
        DNSStubListener = "no";
      };
    };

    # -------------------------------------------------------------------------
    # Systemd Services, VPN Ordering & Resource Limits
    # -------------------------------------------------------------------------
    systemd.services = {
      adguardhome = let
        waitSystemVpn = adg.systemVpnEnabled && !cfg.adguard.bypassSystemVpn;
        vpnUnit = "wg-quick-${adg.systemVpnIface}.service";
      in {
        wants = optional waitSystemVpn vpnUnit;
        after = optional waitSystemVpn vpnUnit;

        serviceConfig = {
          LoadCredential = ["admin-password:${toString cfg.adguard.passwordSecret}"];
          ExecStartPre = lib.mkAfter ["${syncAdminScript}/bin/adguardhome-admin-sync"];
          Group = mkIf (cfg.adguard.bypassSystemVpn && adg.systemVpnBypassActive) adg.systemVpnBypassGroup;
          # 1.7M+ filter rules peak near ~1 GiB during reload/compilation
          MemoryHigh = "1G";
          MemoryMax = "1536M";
        };

        unitConfig = {
          StartLimitIntervalSec = lib.mkForce 0;
        };
      };
    };

    # -------------------------------------------------------------------------
    # AdGuard Home Native NixOS Service Configuration
    # -------------------------------------------------------------------------
    services.adguardhome = {
      enable = true;
      mutableSettings = true;
      settings = {
        http.address = "127.0.0.1:${toString cfg.adguard.port}";
        querylog = {
          interval = cfg.adguard.querylogInterval;
        };
        dns = {
          bind_hosts = ["0.0.0.0"];
          port = 53;
          upstream_dns = cfg.adguard.upstreamDns;
          fallback_dns = cfg.adguard.fallbackDns;
          bootstrap_dns = [
            "9.9.9.9"
            "1.1.1.1"
            "149.112.112.112"
            "1.0.0.1"
          ];
          upstream_mode = cfg.adguard.upstreamMode;
          fastest_addr = true;
          cache_size = 67108864; # 64 MB DNS Cache
          cache_ttl_min = 300; # 5 min minimum TTL
          cache_optimistic = true;
          edns_client_subnet.enabled = false;
          enable_dnssec = true;
          refuse_any = true;
          ratelimit = cfg.adguard.ratelimit;
          ratelimit_whitelist = [
            "127.0.0.1"
            "::1"
          ];
          use_private_ptr_resolvers = cfg.adguard.routerIp != null;
          local_ptr_upstreams = optionals (cfg.adguard.routerIp != null) [cfg.adguard.routerIp];
          # Prevent NixOS-generated /etc/hosts loopback entries (e.g. Caddy vhosts) from leaking 127.0.0.x to LAN/Tailscale clients
          hostsfile_enabled = false;
          trusted_proxies = [
            "127.0.0.0/8"
            "::1/128"
          ];
        };
        filtering = {
          protection_enabled = true;
          filtering_enabled = true;
          rewrites_enabled = true;
          safe_search = {
            enabled = cfg.adguard.safeSearch.enable;
            inherit (cfg.adguard.safeSearch) bing duckduckgo ecosia google pixabay yandex youtube;
          };
          rewrites =
            autoSingleRewrites
            ++ uniformRewrites
            ++ [
              {
                domain = healthProbeDomain;
                answer = "127.0.0.1";
                enabled = true;
              }
            ];
        };
        user_rules =
          optionals (cfg.adguard.tailscaleIp != null && cfg.adguard.lanIp != null) (
            lib.concatMap (
              domain:
                mkSplitUserRules {
                  inherit domain;
                  lanAnswer = cfg.adguard.lanIp;
                  tailscaleAnswer = cfg.adguard.tailscaleIp;
                }
            )
            autoSplitDomains
          )
          ++ customSplitUserRules;
        filters = [
          {
            enabled = true;
            name = "AdGuard DNS filter";
            url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
            id = 1;
          }
          {
            enabled = true;
            name = "HaGeZi Multi PRO";
            url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/pro.txt";
            id = 2;
          }
          {
            enabled = true;
            name = "HaGeZi Threat Intelligence Feeds (TIF)";
            url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/tif.txt";
            id = 3;
          }
          {
            enabled = true;
            name = "OISD Big";
            url = "https://big.oisd.nl";
            id = 4;
          }
          {
            enabled = true;
            name = "HaGeZi Gambling";
            url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/gambling.txt";
            id = 5;
          }
          {
            enabled = true;
            name = "OISD NSFW";
            url = "https://nsfw.oisd.nl";
            id = 6;
          }
        ];
      };
    };

    server.backup.paths = ["/var/lib/private/AdGuardHome/AdGuardHome.yaml"];

    server.services.adguard = {
      name = "AdGuard Home";
      port = cfg.adguard.port;
      subdomain = cfg.adguard.subdomain;
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 40;
        category = "Netzwerk & Sicherheit";
        desc = "Zentraler DNS-Resolver mit Tracking- & Werbeblocker, lokalen Split-DNS-Rewrites und Query-Analyse.";
        color = "#68bc71";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><path d="m9 12 2 2 4-4"/></svg>'';
      };
      monitors = [
        {
          name = "AdGuard Home";
          type = "http";
          path = "/";
          group = "Netzwerk & Infrastruktur";
          order = 160;
        }
        {
          name = "AdGuard DNS";
          type = "dns";
          hostname = "google.com";
          dnsResolveServer = "127.0.0.1";
          dnsResolveType = "A";
          interval = 30;
          retryInterval = 30;
          group = "Netzwerk & Infrastruktur";
          order = 170;
        }
      ];
      check = {
        enable = true;
        order = 50;
        label = "adguard check";
        command = ["adguard" "check"];
      };
      health = {
        units = lib.optional cfg.adguard.watchdog.enable "adguardhome.service";
        inherit (cfg.adguard.watchdog) failureThreshold startGraceSec;
        notifyBin = adg.notifyBin;
        probes = [
          {
            name = "Web UI";
            url = "http://127.0.0.1:${toString cfg.adguard.port}/login.html";
            expectStatus = [200];
          }
          {
            name = "DNS engine";
            type = "dns";
            port = 53;
            query = healthProbeDomain;
          }
        ];
      };
    };
  };
}
