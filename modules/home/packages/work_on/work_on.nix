{pkgs, ...}: let
  workOn = pkgs.writeShellApplication {
    name = "work_on";
    # hyprctl comes from the session when running under Hyprland
    runtimeInputs = with pkgs; [typst zathura jq coreutils findutils gnused fzf];
    text = builtins.readFile ./work_on.sh;
  };
in {
  home.packages = [workOn];

  xdg.configFile."fish/completions/work_on.fish".text = ''
    complete -c work_on -s t -l template -x -d "Typst template" \
      -a "(find ~/.local/share/typst/packages/local -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null)"
    complete -c work_on -s l -l list-templates -d "List available templates"
    complete -c work_on -s n -l no-viewer -d "Do not open zathura"
    complete -c work_on -s h -l help -d "Show help"
    complete -c work_on -F
  '';
}
