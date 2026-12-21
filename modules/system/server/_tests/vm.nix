# End-to-end NixOS VM test for the server modules (supervisor, hardening, firewall).
#
# Boots the real server modules with fake secrets plus two clients:
#   lan      - 192.168.1.0/24 (eth1 of the server): allowed source network
#   outsider - 192.168.2.0/24 (eth2 of the server): interface allowed, source not
#
# Run (needs the files to be tracked by git, staging is enough):
#   nix build -L --impure -f modules/system/server/_tests/vm.nix
# Interactive debugging:
#   nix build --impure -f modules/system/server/_tests/vm.nix driverInteractive && ./result/bin/nixos-test-driver
{
  flake ? builtins.getFlake (toString ../../../..),
}: let
  inherit (flake) inputs;
  # Exactly the nixpkgs revision haven is built from
  pkgs = import flake.nixosConfigurations.haven.pkgs.path {
    system = "x86_64-linux";
    config.allowUnfree = true;
  };
  inherit (pkgs) lib;

  mod = import ../../../../lib/mod.nix {inherit lib;} ../../../.. "modules/system";

  secrets = {
    services_password = "Test-Password-1234";
    email = "admin@example.test";
    ntfy_publish_token = "tk_supervisortesttoken0000000000";
    smb_data_password = "Smb-Test-Password-5678";
  };

  # Minimal stand-in for sops-nix: same option surface the modules use, secrets
  # materialised by tmpfiles before any service starts.
  sopsStub = {config, ...}: {
    options.sops.secrets = lib.mkOption {
      default = {};
      type = lib.types.attrsOf (lib.types.submodule ({name, ...}: {
        freeformType = lib.types.attrsOf lib.types.anything;
        options = {
          path = lib.mkOption {
            type = lib.types.str;
            default = "/run/secrets/${name}";
          };
          owner = lib.mkOption {
            type = lib.types.str;
            default = "root";
          };
          # Same root-only default as modules/system/sops.nix
          group = lib.mkOption {
            type = lib.types.str;
            default = "root";
          };
          mode = lib.mkOption {
            type = lib.types.str;
            default = "0400";
          };
        };
      }));
    };
    config = {
      sops.secrets = lib.mapAttrs (_: _: {}) secrets;
      systemd.tmpfiles.rules =
        ["d /run/secrets 0751 root root -"]
        ++ lib.mapAttrsToList (n: s: "f+ ${s.path} ${s.mode} ${s.owner} ${s.group} - ${secrets.${n} or "unused"}") config.sops.secrets;
    };
  };

  canaryScript = pkgs.writeText "canary.py" ''
    import http.server, os, time

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if os.path.exists("/run/canary-hang"):
                time.sleep(3600)
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")

        def log_message(self, *args):
            pass

    http.server.HTTPServer(("127.0.0.1", 18080), Handler).serve_forever()
  '';
in
  pkgs.testers.runNixOSTest {
    name = "server-supervision-hardening-firewall";

    node = {
      specialArgs = {inherit inputs mod;};
      pkgsReadOnly = false;
    };

    nodes = {
      lan = {pkgs, ...}: {
        environment.systemPackages = with pkgs; [curl dnsutils netcat-openbsd samba];
      };

      outsider = {pkgs, ...}: {
        virtualisation.vlans = [2];
        environment.systemPackages = with pkgs; [curl dnsutils netcat-openbsd];
      };

      server = {
        config,
        pkgs,
        ...
      }: {
        imports =
          mod "server"
          ++ [
            ../../../../configurations/hosts/custom-values.nix
            sopsStub
          ];

        virtualisation = {
          vlans = [1 2];
          memorySize = 4096;
          cores = 4;
          diskSize = 8192;
        };

        networking.nftables.enable = true;
        users.users.luka = {
          isNormalUser = true;
          extraGroups = ["wheel"];
        };

        environment.systemPackages = with pkgs; [curl jq sqlite util-linux];

        server = {
          enable = true;
          # The media stack needs a real WireGuard config; it has no place here
          arr.enable = false;

          firewall = {
            interfaces = ["eth1" "eth2"];
            allowedSources = {
              ipv4 = ["192.168.1.0/24"];
              ipv6 = ["fe80::/10" "fd00::/8"];
            };
          };

          # Slow-query logs mean nothing on an emulated CI runner and only add load
          postgresql.logging.logMinDurationStatement = -1;

          # Fast supervision cadence for the test
          supervisor = {
            intervalSec = 15;
            restartCooldownSec = 0;
            failedRecovery.initialDelaySec = 5;
            reminderIntervalSec = 0;
            systemdDefaults = {
              restartSec = "1s";
              restartMaxDelaySec = "2s";
              startLimitBurst = 10;
              startLimitIntervalSec = 300;
            };
          };

          notify = {
            enable = true;
            exemptHosts = ["127.0.0.1" "::1"];
          };

          adguard = {
            enable = true;
            lanIp = config.networking.primaryIPAddress;
          };

          postgresql = {
            enable = true;
            memory = {
              sharedBuffers = "128MB";
              effectiveCacheSize = "512MB";
            };
          };

          vaultwarden.enable = true;
          openssh.enable = true;
          uptime-kuma.enable = true;
          beszel.enable = true;

          samba = {
            enable = true;
            users.luka.passwordFile = config.sops.secrets.smb_data_password.path;
            shares.data.path = "/srv/data";
          };

          immich = {
            enable = true;
            machineLearning.enable = false;
            admin = {
              enable = true;
              emailFile = config.sops.secrets.email.path;
              passwordFile = config.sops.secrets.services_password.path;
            };
          };

          paperless = {
            enable = true;
            officeSupport.enable = false;
            passwordFile = config.sops.secrets.services_password.path;
          };

          # Synthetic services with controllable failure modes
          services = {
            canary = {
              name = "Canary";
              health = {
                units = ["canary.service"];
                failureThreshold = 2;
                startGraceSec = 0;
                probes = [
                  {
                    name = "HTTP";
                    url = "http://127.0.0.1:18080/";
                    expectBody = "ok";
                    timeout = 2;
                  }
                ];
              };
            };
            canary-dependent = {
              name = "Canary Dependent";
              health = {
                units = ["canary-dependent.service"];
                dependsOn = ["canary"];
                failureThreshold = 2;
                startGraceSec = 0;
                probes = [
                  {
                    name = "Upstream";
                    url = "http://127.0.0.1:18080/";
                    timeout = 2;
                  }
                ];
              };
            };
          };
        };

        systemd.services = {
          canary = {
            wantedBy = ["multi-user.target"];
            serviceConfig = {
              ExecStartPre = "${pkgs.bash}/bin/bash -c '! test -e /run/canary-broken'";
              ExecStart = "${pkgs.python3}/bin/python3 ${canaryScript}";
            };
          };
          canary-dependent = {
            wantedBy = ["multi-user.target"];
            serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
          };
        };
      };
    };

    testScript = {nodes, ...}: let
      srv = nodes.server;
      lanIp = srv.networking.primaryIPAddress;
      lanIp6 = (builtins.head srv.networking.interfaces.eth1.ipv6.addresses).address;
      outsideIp = (builtins.head srv.networking.interfaces.eth2.ipv4.addresses).address;
      pw = secrets.services_password;
    in ''
      import json

      def sup_status(svc=None):
          out = server.succeed("server-supervisor status --json")
          data = json.loads(out)
          states = {s["key"]: s for s in data["services"]}
          return states if svc is None else states[svc]

      def run_pass():
          server.succeed("systemctl start server-supervisor.service")

      def nrestarts(unit):
          return int(server.succeed(f"systemctl show -p NRestarts --value {unit}").strip())

      def main_pid(unit):
          return server.succeed(f"systemctl show -p MainPID --value {unit}").strip()

      def alerts():
          out = server.succeed(
              "curl -sf -u luka:${pw} 'http://127.0.0.1:2586/alerts/json?poll=1&since=all'"
          )
          return [json.loads(l)["message"] for l in out.splitlines() if l.strip()]

      def wait_alert(needle, timeout=120):
          server.wait_until_succeeds(
              "curl -sf -u luka:${pw} 'http://127.0.0.1:2586/alerts/json?poll=1&since=all' "
              f"| grep -F {json.dumps(needle)}",
              timeout=timeout,
          )

      start_all()

      with subtest("boot: all units come up, nothing failed"):
          server.wait_for_unit("multi-user.target", timeout=900)
          for unit in [
              "adguardhome.service", "caddy.service", "postgresql.service", "vaultwarden.service",
              "ntfy-sh.service", "uptime-kuma.service", "beszel-hub.service", "server-dashboard-api.service",
              "immich-server.service", "paperless-web.service", "samba-smbd.service", "sshd.service",
              "canary.service", "server-supervisor.timer",
          ]:
              server.wait_for_unit(unit, timeout=600)
          server.wait_for_unit("immich-bootstrap.service", timeout=600)
          server.wait_for_unit("uptime-kuma-sync.service", timeout=300)
          server.wait_for_unit("beszel-sync.service", timeout=300)
          server.wait_until_succeeds("test -z \"$(systemctl list-units --state=failed --no-legend --plain)\"", timeout=300)

      with subtest("hardened helpers did their job"):
          # AdGuard admin credentials synced by the in-sandbox ExecStartPre
          server.wait_until_succeeds(
              "curl -sf -o /dev/null -X POST -H 'Content-Type: application/json' "
              "-d '{\"name\":\"luka\",\"password\":\"${pw}\"}' http://127.0.0.1:3000/control/login",
              timeout=120,
          )
          # Immich admin provisioned by the DynamicUser bootstrap
          server.succeed(
              "curl -sf -X POST -H 'Content-Type: application/json' "
              "-d '{\"email\":\"${secrets.email}\",\"password\":\"${pw}\"}' "
              "http://127.0.0.1:2283/api/auth/login | jq -e .accessToken"
          )
          server.succeed("curl -sf http://127.0.0.1:9095/api/stats | grep -q '\"system\"'")
          # Fresh Uptime Kuma: sync skips until an admin exists, then writes the DB
          # from inside its sandbox (ReadWritePaths on the DynamicUser state)
          server.succeed("journalctl -u uptime-kuma-sync | grep -q 'no admin user yet'")
          server.succeed(
              "sqlite3 /var/lib/private/uptime-kuma/kuma.db "
              "\"INSERT INTO user (username, password, active) VALUES ('luka', 'x', 1)\""
          )
          server.succeed("systemctl restart uptime-kuma-sync.service")
          server.wait_for_unit("uptime-kuma.service")
          count = int(server.succeed("sqlite3 /var/lib/private/uptime-kuma/kuma.db 'SELECT COUNT(*) FROM monitor'").strip())
          assert count > 0, "uptime-kuma-sync did not create monitors"
          for unit in ["uptime-kuma-sync", "beszel-sync", "immich-bootstrap", "server-dashboard-api",
                       "beszel-hub", "server-supervisor"]:
              score = server.succeed(
                  f"systemd-analyze security --no-pager {unit}.service | tail -1 | grep -oE '[0-9]+\\.[0-9]+' | head -1"
              ).strip()
              print(f"exposure {unit}: {score}")
              assert float(score) <= 5.5, f"{unit} exposure {score} too high"

      with subtest("supervisor: everything converges to healthy"):
          def all_healthy(_):
              run_pass()
              states = sup_status()
              bad = {k: (v["state"], v["details"]) for k, v in states.items()
                     if v["units"] and v["state"] != "healthy"}
              if bad:
                  print(f"not yet healthy: {bad}")
              return not bad
          retry(all_healthy, timeout_seconds=600)
          server.succeed("server-supervisor check")
          server.succeed("server-supervisor status")
          # From here on passes are driven manually for deterministic assertions
          server.succeed("systemctl stop server-supervisor.timer")

      with subtest("supervisor: hung service is restarted and alerted, recovery announced"):
          before = main_pid("canary.service")
          server.succeed("touch /run/canary-hang")
          run_pass()  # 1/2: degraded, dependent blocked (not counted)
          assert sup_status("canary")["state"] == "degraded", sup_status("canary")
          assert sup_status("canary-dependent")["state"] == "blocked", sup_status("canary-dependent")
          run_pass()  # 2/2: threshold reached -> restart
          # the hung handler never returns; only the restart can replace the process
          server.succeed("rm /run/canary-hang")
          server.wait_until_succeeds(f"test \"$(systemctl show -p MainPID --value canary.service)\" != {before}")
          wait_alert("Canary: unhealthy for 2 consecutive checks")
          server.wait_for_unit("canary.service")
          retry(lambda _: (run_pass(), sup_status("canary")["state"] == "healthy")[1], timeout_seconds=60)
          wait_alert("Canary: recovered and healthy again")
          # the dependent was never restarted while its dependency was broken
          assert nrestarts("canary-dependent.service") == 0
          assert main_pid("canary-dependent.service") != "0"

      with subtest("supervisor: circuit breaker pauses restarts after maxProbeRestarts"):
          server.succeed("server-supervisor reset canary")
          server.succeed("touch /run/canary-hang")
          def paused(_):
              run_pass()
              return sup_status("canary")["state"] == "paused"
          retry(paused, timeout_seconds=180)
          wait_alert("Automatic restarts paused")
          server.succeed("rm /run/canary-hang")
          server.succeed("systemctl restart canary.service")
          server.succeed("server-supervisor reset canary")
          retry(lambda _: (run_pass(), sup_status("canary")["state"] == "healthy")[1], timeout_seconds=60)

      with subtest("systemd: crash is restarted by Restart= without supervisor involvement"):
          pid = main_pid("vaultwarden.service")
          server.succeed(f"kill -9 {pid}")
          server.wait_until_succeeds(f"test \"$(systemctl show -p MainPID --value vaultwarden.service)\" != {pid}")
          server.wait_until_succeeds("systemctl is-active vaultwarden.service")
          server.wait_until_succeeds("curl -sf http://127.0.0.1:8222/alive")

      with subtest("real service: SIGSTOPped Uptime Kuma is detected and restarted"):
          pid = main_pid("uptime-kuma.service")
          server.succeed(f"kill -STOP {pid}")
          def restarted(_):
              run_pass()
              return main_pid("uptime-kuma.service") not in (pid, "0")
          retry(restarted, timeout_seconds=240)
          wait_alert("Uptime Kuma: unhealthy for")

      with subtest("start limit: OnFailure alert with journal context, then automatic revival"):
          server.succeed("systemctl reset-failed canary.service")
          server.succeed("touch /run/canary-broken")
          server.succeed("systemctl kill -s KILL canary.service")
          server.wait_until_succeeds("systemctl is-failed canary.service", timeout=120)
          wait_alert("canary.service entered failed state")
          server.succeed("rm /run/canary-broken")
          # supervisor revives it after failedRecovery.initialDelaySec
          def revived(_):
              run_pass()
              return server.execute("systemctl is-active canary.service")[0] == 0
          retry(revived, timeout_seconds=120)
          retry(lambda _: (run_pass(), sup_status("canary")["state"] == "healthy")[1], timeout_seconds=60)
          wait_alert("Canary: recovered and healthy again")

      with subtest("supervisor never acts while switch-to-configuration holds its lock"):
          server.succeed("mkdir -p /run/nixos && touch /run/nixos/switch-to-configuration.lock")
          server.succeed(
              "systemd-run --unit=fake-switch /run/current-system/sw/bin/flock -x "
              "/run/nixos/switch-to-configuration.lock /run/current-system/sw/bin/sleep 60"
          )
          server.wait_for_unit("fake-switch.service")
          # the FLOCK must be on exactly this file's inode
          server.wait_until_succeeds(
              "grep -q \"FLOCK.*:$(stat -c %i /run/nixos/switch-to-configuration.lock) \" /proc/locks"
          )
          server.succeed("touch /run/canary-hang")
          run_pass()
          run_pass()
          run_pass()
          server.succeed("journalctl -u server-supervisor.service | grep -q 'switch-to-configuration is in progress'")
          assert sup_status("canary")["state"] == "healthy", "state must be untouched during a switch"
          server.succeed("rm /run/canary-hang")
          server.succeed("systemctl stop fake-switch")

      with subtest("firewall: LAN allowed, foreign sources rejected (IPv4 and global IPv6)"):
          lan.wait_until_succeeds("curl -sf -m 5 http://${lanIp}/ -o /dev/null", timeout=60)
          lan.succeed("dig +short +time=3 @${lanIp} supervisor-probe.adguard.internal | grep -qx 127.0.0.1")
          lan.succeed("nc -z -w 3 ${lanIp} 22")
          lan.succeed("nc -z -w 3 ${lanIp} 445")
          lan.fail("curl -sf -m 5 'http://[${lanIp6}]/' -o /dev/null")
          lan.fail("nc -z -w 3 ${lanIp6} 22")
          outsider.fail("curl -sf -m 5 http://${outsideIp}/ -o /dev/null")
          outsider.fail("dig +short +time=2 +tries=1 @${outsideIp} supervisor-probe.adguard.internal | grep -q .")
          outsider.fail("nc -z -w 3 ${outsideIp} 22")
          outsider.fail("nc -z -w 3 ${outsideIp} 445")

      with subtest("samba: login required, encryption enforced, accounts synced"):
          smb = "smbclient //${lanIp}/data -m SMB3"
          login = "-U 'luka%${secrets.smb_data_password}'"
          server.succeed("pdbedit -L | grep -q '^luka:'")
          # Guests and wrong passwords are refused
          lan.fail(f"{smb} -N -c ls")
          lan.fail(f"{smb} -U 'luka%wrong-password' -c ls")
          # The right login works and can write
          lan.succeed(f"{smb} {login} --client-protection=encrypt -c 'put /etc/hostname smb-probe; ls smb-probe'")
          server.succeed("test -f /srv/data/smb-probe && stat -c %U /srv/data/smb-probe | grep -qx luka")
          # A client that cannot encrypt (SMB 2.1 has no encryption) is turned away;
          # SMB3 clients must encrypt once the server requires it, so they always do
          lan.fail(f"smbclient //${lanIp}/data -m SMB2_10 {login} -c ls")
          # A new password reaches Samba through the sync unit, the old one stops working
          server.succeed("echo -n 'Rotated-Password-9' > /run/secrets/smb_data_password && systemctl restart samba-users.service")
          lan.fail(f"{smb} {login} -c ls")
          lan.succeed(f"{smb} -U 'luka%Rotated-Password-9' --client-protection=encrypt -c ls")

      with subtest("nothing ended up failed"):
          server.succeed("systemctl start server-supervisor.timer")
          run_pass()
          server.succeed("server-supervisor check")
          server.succeed("test -z \"$(systemctl list-units --state=failed --no-legend --plain)\"")
          print(server.succeed("server-supervisor status"))
          for message in alerts():
              print("ALERT:", message.splitlines()[0])
    '';
  }
