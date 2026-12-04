{pkgs, ...}: {
  home.packages = with pkgs; [
    pkgs.claude-code
  ];
}
