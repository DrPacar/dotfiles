{pkgs, ...}: {
  environment.systemPackages = with pkgs; [
    # Lets Ghostty sessions (TERM=xterm-ghostty) work over SSH, also as root
    ghostty.terminfo

    # file & disk
    fd
    ripgrep
    bat
    eza
    duf
    cifs-utils
    # network
    nmap
    dig
    traceroute
    # archives
    zip
    unzip
    # downloading
    wget
    curl
    # general
    git
    jq
  ];
}
