{pkgs, ...}: let
  kdeconnect = pkgs.kdePackages.kdeconnect-kde;

  sendFile = pkgs.writeShellApplication {
    name = "send_file";
    runtimeInputs = with pkgs; [fzf kdeconnect coreutils gnugrep gawk gnused libnotify];
    text = builtins.readFile ./send_file.sh;
  };
in {
  home.packages = [sendFile];

  xdg.configFile."fish/completions/send_file.fish".text = ''
    complete -c send_file -s d -l device -x -d "Send to this device" \
      -a "(${kdeconnect}/bin/kdeconnect-cli -a --name-only 2>/dev/null)"
    complete -c send_file -s t -l text -x -d "Send text instead of a file"
    complete -c send_file -s n -l no-auto -d "Ask for the device even if only one is reachable"
    complete -c send_file -s h -l help -d "Show help"
    complete -c send_file -F
  '';
}
