{
  config,
  inputs,
  pkgs,
  lib,
  ...
}: let
  hostName = config.networking.hostName;

  listYamlFiles = dir:
    if builtins.pathExists dir
    then let
      entries = builtins.readDir dir;
      yamlNames = lib.filter (
        name: entries.${name} == "regular" && lib.hasSuffix ".yaml" name
      ) (builtins.attrNames entries);
    in
      map (name: dir + "/${name}") yamlNames
    else [];

  commonFiles = listYamlFiles ../../secrets/common;
  hostFiles = listYamlFiles ../../secrets/hosts/${hostName};

  extractKeys = file: let
    content = builtins.readFile file;
    lines = lib.splitString "\n" content;
    extractKey = line: let
      m = builtins.match "^([a-zA-Z0-9_-]+):.*" line;
    in
      if m != null && (builtins.head m) != "sops"
      then builtins.head m
      else null;
  in
    builtins.filter (x: x != null) (map extractKey lines);

  mkSecretEntry = file: name: {
    inherit name;
    value = {
      sopsFile = file;
      # Root-only unless a module grants a service user or group access; a wheel
      # default would let every process of the admin user read every secret
      owner = lib.mkDefault "root";
      group = lib.mkDefault "root";
      mode = lib.mkDefault "0400";
    };
  };

  allSecrets = builtins.listToAttrs (
    lib.concatMap (file: map (mkSecretEntry file) (extractKeys file)) (commonFiles ++ hostFiles)
  );
in {
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  sops = {
    defaultSopsFormat = "yaml";
    age.keyFile = "/home/${config.user.primary}/.config/sops/age/keys.txt";

    secrets = allSecrets;
  };

  environment.systemPackages = with pkgs; [
    sops
    age
  ];
}
