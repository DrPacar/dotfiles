# Central ingress policy for server services.
#
# Modules register the ports they need under `server.firewall.rules.<name>`; this
# module renders them either as plain NixOS firewall openings (optionally scoped to
# interfaces) or, when source networks are configured, as nftables rules that also
# match the client address family and prefix. With sources set, a port is reachable
# only from the listed networks: an accidental router port-forward or a future ISP
# IPv6 rollout (global addresses on the LAN) cannot expose DNS/HTTP/SSH/SMB.
{
  config,
  lib,
  ...
}: let
  inherit (lib) concatMapStringsSep concatStringsSep mkIf mkMerge mkOption optional optionals types;
  cfg = config.server;
  fwCfg = cfg.firewall;

  ipv4Type = types.strMatching "[0-9.]+(/[0-9]+)?";
  ipv6Type = types.strMatching "[0-9a-fA-F:]+(/[0-9]+)?";

  rules = lib.filterAttrs (_: r: r.enable && (r.tcp != [] || r.udp != [])) fwCfg.rules;

  isRestricted = r: r.sources.ipv4 != [] || r.sources.ipv6 != [];
  plainRules = lib.filterAttrs (_: r: !isRestricted r) rules;
  restrictedRules = lib.filterAttrs (_: r: isRestricted r) rules;

  set = items: "{ ${concatStringsSep ", " items} }";
  quote = s: "\"${s}\"";

  renderRule = name: r: let
    iif = lib.optionalString (r.interfaces != []) "iifname ${set (map quote r.interfaces)} ";
    portSet = ports: set (map toString (lib.unique ports));
    proto = family: addrs:
      optionals (addrs != []) (
        optional (r.tcp != []) "${iif}${family} saddr ${set addrs} tcp dport ${portSet r.tcp} accept comment \"server:${name}\""
        ++ optional (r.udp != []) "${iif}${family} saddr ${set addrs} udp dport ${portSet r.udp} accept comment \"server:${name}\""
      );
  in
    proto "ip" r.sources.ipv4 ++ proto "ip6" r.sources.ipv6;

  # Plain openings grouped per interface (or globally when no interfaces are set)
  plainGlobal = lib.filterAttrs (_: r: r.interfaces == []) plainRules;
  plainScoped = lib.filterAttrs (_: r: r.interfaces != []) plainRules;
  scopedInterfaces = lib.unique (lib.concatMap (r: r.interfaces) (builtins.attrValues plainScoped));
  portsOn = iface: proto:
    lib.unique (lib.concatMap (r: r.${proto}) (builtins.filter (r: builtins.elem iface r.interfaces) (builtins.attrValues plainScoped)));
in {
  options.server.firewall = {
    interfaces = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["eno1" "tailscale0"];
      description = "Default interfaces on which server services accept connections (empty = all interfaces). Loopback and trusted interfaces are always allowed by the NixOS firewall.";
    };

    allowedSources = {
      ipv4 = mkOption {
        type = types.listOf ipv4Type;
        default = [];
        example = ["192.168.0.0/24" "100.64.0.0/10"];
        description = "Default IPv4 source networks allowed to reach server ports. When either list is non-empty, unlisted sources (and the other address family, if its list is empty) are rejected. Requires nftables.";
      };

      ipv6 = mkOption {
        type = types.listOf ipv6Type;
        default = [];
        example = ["fe80::/10" "fd00::/8"];
        description = "Default IPv6 source networks allowed to reach server ports (see allowedSources.ipv4).";
      };
    };

    rules = mkOption {
      default = {};
      description = "Ingress openings registered by server modules.";
      type = types.attrsOf (types.submodule {
        options = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Whether this opening is rendered.";
          };

          tcp = mkOption {
            type = types.listOf types.port;
            default = [];
            description = "TCP ports to open.";
          };

          udp = mkOption {
            type = types.listOf types.port;
            default = [];
            description = "UDP ports to open.";
          };

          interfaces = mkOption {
            type = types.listOf types.str;
            default = fwCfg.interfaces;
            defaultText = lib.literalExpression "config.server.firewall.interfaces";
            description = "Interfaces this opening applies to (empty = all).";
          };

          sources = {
            ipv4 = mkOption {
              type = types.listOf ipv4Type;
              default = fwCfg.allowedSources.ipv4;
              defaultText = lib.literalExpression "config.server.firewall.allowedSources.ipv4";
              description = "Allowed IPv4 source networks (both lists empty = unrestricted).";
            };

            ipv6 = mkOption {
              type = types.listOf ipv6Type;
              default = fwCfg.allowedSources.ipv6;
              defaultText = lib.literalExpression "config.server.firewall.allowedSources.ipv6";
              description = "Allowed IPv6 source networks (both lists empty = unrestricted).";
            };
          };
        };
      });
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = restrictedRules == {} || config.networking.nftables.enable;
        message = "server.firewall: source-restricted rules (${concatStringsSep ", " (builtins.attrNames restrictedRules)}) require networking.nftables.enable = true.";
      }
    ];

    networking.firewall = mkMerge [
      {
        allowedTCPPorts = lib.unique (lib.concatMap (r: r.tcp) (builtins.attrValues plainGlobal));
        allowedUDPPorts = lib.unique (lib.concatMap (r: r.udp) (builtins.attrValues plainGlobal));
        interfaces = lib.genAttrs scopedInterfaces (iface: {
          allowedTCPPorts = portsOn iface "tcp";
          allowedUDPPorts = portsOn iface "udp";
        });
      }
      (mkIf (restrictedRules != {}) {
        extraInputRules = concatMapStringsSep "\n" (line: line) (lib.concatLists (lib.mapAttrsToList renderRule restrictedRules));
      })
    ];
  };
}
