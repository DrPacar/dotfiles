# End-to-end NixOS VM test for networking.systemVPN.
#
# Topology (addresses are assigned by the test framework, nodes numbered by name):
#   client  192.168.1.1   haven-like: host resolver, group + cgroup bypass, watchdog
#   roamer  192.168.1.2   tunnel resolver mode (DNS through the tunnel)
#   router  192.168.1.3 / 192.168.2.3   LAN gateway, echo server on :8000 ("the internet")
#   vpn     192.168.2.4   WireGuard server 10.2.0.1, NAT, DNS for tunnel.test
#
# The echo server answers with the caller's address, so every request shows its path:
#   192.168.2.4 = through the tunnel, 192.168.1.1 = direct via the LAN gateway.
#
# Before the VM test, insecure configurations are evaluated and must be rejected
# by the module's assertions.
#
# Run (needs the files to be tracked by git, staging is enough):
#   nix build -L --impure -f modules/system/network/system_vpn/_tests/vm.nix
{
  flake ? builtins.getFlake (toString ../../../../..),
}: let
  # Exactly the nixpkgs revision haven is built from
  pkgs = import flake.nixosConfigurations.haven.pkgs.path {system = "x86_64-linux";};
  inherit (pkgs) lib;

  mod = import ../../../../../lib/mod.nix {inherit lib;} ../../../../.. "modules/system";

  # Throwaway keys, used only inside this test
  keys = {
    server = {
      private = "CHV2NA9yAYFJELNIvNy1ZvQHMyX29eeQKBZXZPY94UQ=";
      public = "a+tjub/IvjizjQQ0+QWx8wN2Lj1IcnX8wV+NWimQFi4=";
    };
    client = {
      private = "CMMuh4JtaLr2D833EChfzniOXJcegrM4h/UQS6cBpFI=";
      public = "s6bC226obl4cdkxaQ3pmvTAjPUgdKkZNcmAeODUWvW0=";
    };
    roamer = {
      private = "uGiJdVwb0xHDeXBIAmKO9MIyLTi9MMRYK3zyPmfiwnE=";
      public = "hCqwPCIwhhlRYFqigvlTta104b4ImyT6KCKipsJ4iDQ=";
    };
  };

  echoUrl = "http://192.168.2.3:8000/";

  wgConf = name: address:
    pkgs.writeText "${name}-wg.conf" ''
      [Interface]
      PrivateKey = ${keys.${name}.private}
      Address = ${address}/32
      DNS = 10.2.0.1

      [Peer]
      PublicKey = ${keys.server.public}
      Endpoint = 192.168.2.4:51820
      AllowedIPs = 0.0.0.0/0, ::/0
      PersistentKeepalive = 5
    '';

  # The config must be a runtime path, not the store: copy it into /run like sops-nix would
  wgConfRuntime = name: address: {
    systemd.tmpfiles.rules = [
      "d /run/wg 0700 root root -"
      "C+ /run/wg/system.conf 0600 root root - ${wgConf name address}"
    ];
  };

  echoServer = pkgs.writeText "echo.py" ''
    import http.server, socket

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            body = self.client_address[0].removeprefix("::ffff:").encode()
            self.send_response(200)
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    class Server(http.server.ThreadingHTTPServer):
        address_family = socket.AF_INET6

    Server(("::", 8000), Handler).serve_forever()
  '';

  # Long-running bypass service with DynamicUser (like ntfy): reports its egress path
  # every second and serves :8080 so replies to incoming connections can be checked.
  bypassDaemon = pkgs.writeText "bypass-daemon.py" ''
    import http.server, os, threading, time, urllib.request

    def report():
        while True:
            try:
                with urllib.request.urlopen("${echoUrl}", timeout=3) as r:
                    source = r.read().decode()
            except Exception:
                source = "error"
            with open("/run/bypass-daemon/source.tmp", "w") as f:
                f.write(source + "\n")
            os.replace("/run/bypass-daemon/source.tmp", "/run/bypass-daemon/source")
            time.sleep(1)

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"pong\n")

        def log_message(self, *args):
            pass

    threading.Thread(target=report, daemon=True).start()
    http.server.ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
  '';

  # ---------------------------------------------------------------------------
  # Assertions: insecure or broken configurations must not evaluate
  # ---------------------------------------------------------------------------
  failedVpnAssertions = extra: let
    # Path arithmetic, not string interpolation: with lazily fetched inputs (Nix 2.36+)
    # an interpolated store path is not valid until something copies it to the store
    evaluated = import (pkgs.path + "/nixos/lib/eval-config.nix") {
      system = "x86_64-linux";
      modules =
        mod "network"
        ++ [
          {
            boot.loader.grub.enable = false;
            fileSystems."/" = {
              device = "none";
              fsType = "tmpfs";
            };
            system.stateVersion = "26.11";
            networking.systemVPN = {
              enable = true;
              physicalInterface = "eth1";
              wgConfFile = lib.mkDefault "/run/wg/system.conf";
              lanSubnets = ["192.168.1.0/24"];
            };
          }
          extra
        ];
    };
    # Only the module's own assertions: other NixOS modules' messages need a full system
    vpnDefinitions =
      lib.filter (d: lib.hasInfix "system_vpn" (toString d.file))
      evaluated.options.assertions.definitionsWithLocations;
    unwrap = v:
      if (v._type or null) == "if"
      then
        (
          if v.condition
          then unwrap v.content
          else []
        )
      else if (v._type or null) == "merge"
      then lib.concatMap unwrap v.contents
      else v;
    vpnAssertions = lib.concatMap (d: unwrap d.value) vpnDefinitions;
  in
    map (a: a.message) (lib.filter (a: !a.assertion) vpnAssertions);

  rejects = name: extra: fragment: let
    failed = failedVpnAssertions extra;
  in
    if lib.any (lib.hasInfix fragment) failed
    then true
    else throw "system-vpn assertion test '${name}' was not rejected (failed: ${builtins.toJSON failed})";

  assertionChecks = [
    (failedVpnAssertions {} == [] || throw "a valid system-vpn config failed: ${builtins.toJSON (failedVpnAssertions {})}")
    (rejects "wildcard matching the physical NIC" {networking.systemVPN.trustedInterfaces = ["eth*"];} "must not match the physical interface")
    (rejects "iptables wildcard matching the physical NIC" {networking.systemVPN.extraTunnelInterfaces = ["et+"];} "must not match the physical interface")
    (rejects "physical NIC listed as trusted" {networking.systemVPN.trustedInterfaces = ["eth1"];} "must not match the physical interface")
    (rejects "IPv4 default route as LAN" {networking.systemVPN.lanSubnets = ["0.0.0.0/0"];} "must not contain a default route")
    (rejects "IPv6 default route as LAN" {networking.systemVPN.lanSubnets = ["::/0"];} "must not contain a default route")
    (rejects "two halves of the IPv4 internet as LAN" {networking.systemVPN.lanSubnets = ["0.0.0.0/1" "128.0.0.0/1"];} "must not contain a default route")
    (rejects "huge IPv6 range as LAN" {networking.systemVPN.lanSubnets = ["2000::/3"];} "must not contain a default route")
    (rejects "unknown bypass service" {networking.systemVPN.bypass.services = ["does-not-exist"];} "not a defined systemd service")
    (rejects "host resolver mode without a resolver" {networking.systemVPN.splitDns.useTunnelResolver = false;} "requires a resolver")
    (rejects "interface name too long" {networking.systemVPN.interfaceName = "wg-way-too-long-name";} "at most 15 characters")
    (rejects "NetworkManager" {networking.networkmanager.enable = true;} "NetworkManager is not supported")
    (rejects "config in the Nix store" {networking.systemVPN.wgConfFile = "${builtins.storeDir}/x-wg.conf";} "must not point to a path in the Nix store")
  ];
in
  assert lib.all (x: x) assertionChecks;
    pkgs.testers.runNixOSTest {
      name = "system-vpn";

      node.specialArgs = {inherit mod;};

      nodes = {
        router = {pkgs, ...}: {
          virtualisation.vlans = [1 2];
          networking.firewall.enable = false;
          boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
          systemd.services.echo-server = {
            wantedBy = ["multi-user.target"];
            serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${echoServer}";
          };
        };

        vpn = {pkgs, ...}: {
          virtualisation.vlans = [2];
          networking.firewall.enable = false;
          boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
          networking.interfaces.eth1.ipv4.routes = [
            {
              address = "192.168.1.0";
              prefixLength = 24;
              via = "192.168.2.3";
            }
          ];
          networking.wireguard.interfaces.wg0 = {
            ips = ["10.2.0.1/24"];
            listenPort = 51820;
            privateKeyFile = toString (pkgs.writeText "server.key" keys.server.private);
            peers = [
              {
                publicKey = keys.client.public;
                allowedIPs = ["10.2.0.2/32"];
              }
              {
                publicKey = keys.roamer.public;
                allowedIPs = ["10.2.0.3/32"];
              }
            ];
          };
          networking.nat = {
            enable = true;
            internalInterfaces = ["wg0"];
            externalInterface = "eth1";
          };
          services.dnsmasq = {
            enable = true;
            resolveLocalQueries = false;
            settings = {
              listen-address = "10.2.0.1";
              bind-dynamic = true;
              no-resolv = true;
              address = ["/tunnel.test/10.9.9.9"];
            };
          };
          environment.systemPackages = [pkgs.curl];
        };

        client = {
          pkgs,
          mod,
          ...
        }: {
          imports = mod "network" ++ [(wgConfRuntime "client" "10.2.0.2")];

          networking = {
            useNetworkd = true;
            useDHCP = false;
            defaultGateway = {
              address = "192.168.1.3";
              interface = "eth1";
            };
            # Stand-in for haven's AdGuard
            nameservers = ["127.0.0.1"];
            firewall.interfaces.wg-system.allowedTCPPorts = [8080];

            systemVPN = {
              enable = true;
              physicalInterface = "eth1";
              wgConfFile = "/run/wg/system.conf";
              lanSubnets = ["192.168.1.0/24"];
              bypass = {
                users = ["alice"];
                services = ["bypass-daemon" "bypass-probe.service" "bypass-skip"];
              };
              splitDns.useTunnelResolver = false;
              watchdog = {
                pingTarget = "10.2.0.1";
                startupGraceSec = 20;
                maxHandshakeAge = 20;
              };
              notifications = {
                enable = true;
                handler = ''echo "$1" >> /var/lib/vpn-alerts.log'';
              };
            };
          };

          services.dnsmasq = {
            enable = true;
            resolveLocalQueries = false;
            settings = {
              listen-address = "127.0.0.1";
              bind-interfaces = true;
              no-resolv = true;
              address = ["/host.test/10.8.8.8"];
            };
          };

          users.users.alice.isNormalUser = true;

          systemd.services.bypass-daemon = {
            wantedBy = ["multi-user.target"];
            serviceConfig = {
              ExecStart = "${pkgs.python3}/bin/python3 ${bypassDaemon}";
              DynamicUser = true;
              RuntimeDirectory = "bypass-daemon";
              RuntimeDirectoryMode = "0755";
            };
          };

          # Like nixos-upgrade: short-lived, network access already in ExecCondition
          systemd.services.bypass-probe = {
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              RuntimeDirectory = "bypass-probe";
              ExecCondition = pkgs.writeShellScript "probe-condition" ''
                ${pkgs.curl}/bin/curl -sf --max-time 5 ${echoUrl} > /run/bypass-probe/condition
              '';
              ExecStart = pkgs.writeShellScript "probe-start" ''
                ${pkgs.curl}/bin/curl -sf --max-time 5 ${echoUrl} > /run/bypass-probe/start
              '';
            };
          };

          # Its own ExecCondition skips it: the bypass hook must not leave an entry behind
          systemd.services.bypass-skip.serviceConfig = {
            Type = "oneshot";
            ExecCondition = "${pkgs.coreutils}/bin/false";
            ExecStart = "${pkgs.coreutils}/bin/true";
          };

          environment.systemPackages = with pkgs; [curl jq wireguard-tools];
        };

        roamer = {
          pkgs,
          mod,
          ...
        }: {
          imports = mod "network" ++ [(wgConfRuntime "roamer" "10.2.0.3")];

          networking = {
            useNetworkd = true;
            useDHCP = false;
            defaultGateway = {
              address = "192.168.1.3";
              interface = "eth1";
            };
            systemVPN = {
              enable = true;
              physicalInterface = "eth1";
              wgConfFile = "/run/wg/system.conf";
              lanSubnets = ["192.168.1.0/24"];
              watchdog.enable = false;
            };
          };

          environment.systemPackages = [pkgs.curl];
        };
      };

      testScript = ''
        import time

        ECHO = "${echoUrl}"
        THROUGH_TUNNEL = "192.168.2.4"
        DIRECT = "192.168.1.1"
        WG = "wg-quick-wg-system.service"

        def egress(machine, prefix=""):
            return machine.succeed(f"{prefix}curl -sf --max-time 5 {ECHO}").strip()

        def daemon_source():
            return client.succeed("cat /run/bypass-daemon/source").strip()

        def wait_daemon_source(expected):
            client.wait_until_succeeds(f"grep -qx {expected} /run/bypass-daemon/source", timeout=30)

        def reject_count():
            out = client.succeed("nft list counter inet system-vpn killswitch_reject")
            return int(out.split("packets")[1].split()[0])

        def alerts():
            return client.succeed("cat /var/lib/vpn-alerts.log 2>/dev/null || true")

        def set_size():
            out = client.succeed("nft -j list set inet system-vpn bypass_units | jq '[.nftables[].set.elem // [] | length] | add'")
            return int(out.strip())

        def run_watchdog():
            client.succeed("systemctl start wg-system-watchdog.service")

        start_all()
        router.wait_for_unit("echo-server.service")
        vpn.wait_for_unit("wireguard-wg0.service")
        vpn.wait_for_unit("dnsmasq.service")
        for m in (client, roamer):
            m.wait_for_unit(WG)
            m.wait_until_succeeds("ping -c1 -W2 -I wg-system 10.2.0.1", timeout=60)
        client.wait_for_unit("bypass-daemon.service")
        # Must be active, or nftables reloads are not propagated to it; a live switch
        # only starts it because multi-user.target wants it
        client.wait_for_unit("system-vpn-bypass-sync.service")
        client.succeed("systemctl list-dependencies --plain multi-user.target | grep -q system-vpn-bypass-sync")
        # Watchdog runs are triggered by the test only
        client.succeed("systemctl stop wg-system-watchdog.timer")

        with subtest("default traffic goes through the tunnel, LAN stays direct"):
            assert egress(client) == THROUGH_TUNNEL
            assert egress(roamer) == THROUGH_TUNNEL
            client.succeed("ping -c1 -W2 192.168.1.3")

        with subtest("built-in self-test passes on both clients"):
            print(client.succeed("system-vpn check"))
            print(roamer.succeed("system-vpn check"))

        with subtest("group bypass goes direct, the same user without it stays in the tunnel"):
            out = client.succeed(f"su alice -c 'system-vpn bypass curl -sf --max-time 5 {ECHO}'").strip()
            assert out == DIRECT, out
            out = client.succeed(f"su alice -c 'curl -sf --max-time 5 {ECHO}'").strip()
            assert out == THROUGH_TUNNEL, out

        with subtest("cgroup bypass works for a DynamicUser service"):
            wait_daemon_source(DIRECT)

        with subtest("cgroup bypass covers ExecCondition and ExecStart"):
            client.succeed("systemctl start bypass-probe.service")
            condition = client.succeed("cat /run/bypass-probe/condition").strip()
            start = client.succeed("cat /run/bypass-probe/start").strip()
            assert condition == DIRECT and start == DIRECT, (condition, start)

        with subtest("finished or skipped bypass services leave no entries in the set"):
            assert set_size() == 2, client.succeed("nft list set inet system-vpn bypass_units")
            client.succeed("systemctl stop bypass-probe.service")
            assert set_size() == 1, client.succeed("nft list set inet system-vpn bypass_units; journalctl -u bypass-probe.service -o cat --no-pager")
            # A skipped run may leave its one entry until its next start, never more
            for _ in range(3):
                client.succeed("systemctl start bypass-skip.service")
            client.succeed("test \"$(systemctl show -p ConditionResult --value bypass-skip.service)\" = no")
            assert set_size() <= 2, client.succeed("nft list set inet system-vpn bypass_units; journalctl -u bypass-skip.service -o cat --no-pager")
            print(client.succeed("system-vpn check"))

        with subtest("replies of a bypassed service to a tunnel peer go back through the tunnel"):
            vpn.succeed("curl -sf --max-time 5 http://10.2.0.2:8080/ | grep -qx pong")

        with subtest("bypass set is restored after it is emptied and after an nftables reload"):
            client.succeed("nft flush set inet system-vpn bypass_units")
            wait_daemon_source(THROUGH_TUNNEL)
            client.succeed("systemctl reload system-vpn-bypass-sync.service")
            wait_daemon_source(DIRECT)
            client.succeed("systemctl reload nftables.service")
            diag = "nft list set inet system-vpn bypass_units; journalctl -u system-vpn-bypass-sync.service -o cat --no-pager"
            # The propagated reload of the sync unit finishes shortly after nftables'
            client.wait_until_succeeds(
                "test \"$(nft -j list set inet system-vpn bypass_units | jq '[.nftables[].set.elem // [] | length] | add')\" = 1",
                timeout=15,
            )
            for _ in range(5):
                time.sleep(1)
                print(f"daemon source after reload: {daemon_source()}")
            assert daemon_source() == DIRECT, client.succeed(diag)

        with subtest("host resolver mode: the local resolver answers, the tunnel link stays out of DNS"):
            client.succeed("resolvectl query --cache=no host.test | grep -q 10.8.8.8")
            client.fail("resolvectl query --cache=no tunnel.test")
            client.succeed("test -z \"$(resolvectl dns wg-system | cut -d: -f2 | tr -d ' ')\"")

        with subtest("tunnel resolver mode: everything resolves through the tunnel"):
            roamer.succeed("resolvectl query --cache=no tunnel.test | grep -q 10.9.9.9")
            roamer.succeed("resolvectl domain wg-system | grep -qF '~.'")

        with subtest("IPv6 outside lanSubnets is rejected, not leaked"):
            before = reject_count()
            client.fail("curl -6 -sf --max-time 3 'http://[2001:db8:1::3]:8000/'")
            assert reject_count() > before

        with subtest("watchdog leaves a freshly restarted tunnel alone"):
            client.succeed(f"systemctl restart {WG}")
            since = client.succeed(f"systemctl show -p ActiveEnterTimestampMonotonic --value {WG}")
            run_watchdog()
            client.succeed("journalctl -u wg-system-watchdog.service -n 5 -o cat | grep -q 'not probing yet'")
            assert client.succeed(f"systemctl show -p ActiveEnterTimestampMonotonic --value {WG}") == since
            client.wait_until_succeeds("ping -c1 -W2 -I wg-system 10.2.0.1", timeout=60)

        with subtest("killswitch: with the tunnel stopped only LAN and bypass get out"):
            client.succeed(f"systemctl stop {WG}")
            before = reject_count()
            client.fail(f"curl -sf --max-time 3 {ECHO}")
            assert reject_count() > before
            client.succeed("ping -c1 -W2 192.168.1.3")
            client.fail("ip rule | grep -q 51820")
            # ntfy / auto-deploy case: bypass still reaches the internet
            client.succeed("rm -f /run/bypass-daemon/source")
            wait_daemon_source(DIRECT)
            # a deliberate stop is not an outage
            run_watchdog()
            assert alerts() == "", alerts()

        with subtest("watchdog reports a start loop once"):
            client.succeed("mv /run/wg/system.conf /run/wg/system.conf.bak")
            client.succeed(f"systemctl start --no-block {WG}")
            client.wait_until_succeeds(f"test \"$(systemctl show -p NRestarts --value {WG})\" -gt 0", timeout=60)
            run_watchdog()
            run_watchdog()
            log = alerts()
            assert "keeps failing to start" in log, log
            assert log.count("\n") == 1, log

        with subtest("tunnel recovers on its own and the watchdog reports it"):
            client.succeed("mv /run/wg/system.conf.bak /run/wg/system.conf")
            client.wait_for_unit(WG, timeout=120)
            client.wait_until_succeeds("ping -c1 -W2 -I wg-system 10.2.0.1", timeout=60)
            client.wait_until_succeeds(
                "systemctl start wg-system-watchdog.service && grep -q 'connectivity restored' /var/lib/vpn-alerts.log",
                timeout=90,
            )
            assert egress(client) == THROUGH_TUNNEL

        with subtest("dead peer: the watchdog restarts the tunnel and alerts"):
            vpn.succeed("systemctl stop wireguard-wg0.service")
            client.wait_until_succeeds(
                "systemctl start wg-system-watchdog.service && grep -q 'Tunnel down' /var/lib/vpn-alerts.log",
                timeout=180,
            )
            vpn.succeed("systemctl start wireguard-wg0.service")
            client.wait_until_succeeds("ping -c1 -W2 -I wg-system 10.2.0.1", timeout=60)
            assert egress(client) == THROUGH_TUNNEL
      '';
    }
