{lib, ...}: let
  inherit (import ../_lib.nix {inherit lib;}) lua mod mkDirectionalBinds;

  workspaceBinds = builtins.concatLists (builtins.genList (
      i: let
        ws = toString (i + 1);
        key = toString (
          if i == 9
          then 0
          else i + 1
        );
      in [
        {_args = ["${mod} + ${key}" (lua "hl.dsp.focus({ workspace = ${ws} })")];}
        {_args = ["${mod} + SHIFT + ${key}" (lua "hl.dsp.window.move({ workspace = ${ws} })")];}
        {_args = ["${mod} + CTRL + ${key}" (lua "hl.dsp.window.move({ workspace = ${ws}, silent = true })")];}
      ]
    )
    10);
in {
  wayland.windowManager.hyprland.settings.bind =
    # Directional focus & window movement (arrow keys + Vim HJKL)
    mkDirectionalBinds {
      buildAction = d: ''hl.dsp.focus({ direction = "${d.dir}" })'';
    }
    ++ mkDirectionalBinds {
      prefix = "${mod} + SHIFT";
      buildAction = d: ''hl.dsp.window.move({ direction = "${d.dir}", group_aware = true })'';
    }
    ++ [
      # Cross-monitor navigation & window moving
      {_args = ["${mod} + O" (lua ''hl.dsp.focus({ monitor = "+1" })'')];}
      {_args = ["${mod} + SHIFT + O" (lua ''hl.dsp.window.move({ monitor = "+1" })'')];}

      # Special workspace (scratchpad)
      {_args = ["${mod} + S" (lua ''hl.dsp.workspace.toggle_special("magic")'')];}
      {_args = ["${mod} + CTRL + S" (lua ''hl.dsp.window.move({ workspace = "special:magic" })'')];}

      # Workspace cycling (keyboard & mouse)
      {_args = ["${mod} + Tab" (lua ''hl.dsp.focus({ workspace = "e+1" })'')];}
      {_args = ["${mod} + SHIFT + Tab" (lua ''hl.dsp.focus({ workspace = "e-1" })'')];}
      {_args = ["${mod} + Page_Down" (lua ''hl.dsp.focus({ workspace = "e+1" })'')];}
      {_args = ["${mod} + Page_Up" (lua ''hl.dsp.focus({ workspace = "e-1" })'')];}
      {_args = ["${mod} + mouse_down" (lua ''hl.dsp.focus({ workspace = "e+1" })'')];}
      {_args = ["${mod} + mouse_up" (lua ''hl.dsp.focus({ workspace = "e-1" })'')];}
    ]
    ++ workspaceBinds;
}
