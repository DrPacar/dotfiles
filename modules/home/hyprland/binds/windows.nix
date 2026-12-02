{lib, ...}: let
  inherit (import ../_lib.nix {inherit lib;}) lua mod horizontalDirections mkDirectionalBinds;

  groupCycleBinds =
    lib.concatMap (
      d: let
        cmd = lua "hl.dsp.group.${d.action}()";
      in [
        {_args = ["${mod} + ALT + ${d.key}" cmd];}
        {_args = ["${mod} + ALT + ${d.vim}" cmd];}
      ]
    )
    horizontalDirections;
in {
  wayland.windowManager.hyprland.settings.bind =
    [
      # Window management & lifecycle
      {_args = ["${mod} + Q" (lua "hl.dsp.window.close()")];}
      {_args = ["${mod} + SHIFT + Q" (lua "hl.dsp.window.kill()")];}
      {_args = ["${mod} + SHIFT + Space" (lua ''hl.dsp.window.float({ action = "toggle" })'')];}
      {_args = ["${mod} + SHIFT + C" (lua "hl.dsp.window.center()")];}
      {_args = ["${mod} + F" (lua "hl.dsp.window.fullscreen({ mode = 0 })")];}
      {_args = ["${mod} + M" (lua "hl.dsp.window.fullscreen({ mode = 1 })")];}
      {_args = ["${mod} + P" (lua "hl.dsp.window.pin()")];}
      {_args = ["${mod} + SHIFT + P" (lua ''hl.dsp.layout("pseudo")'')];}
      {_args = ["${mod} + T" (lua ''hl.dsp.layout("togglesplit")'')];}

      # Fast native window focus cycling
      {_args = ["ALT + Tab" (lua "hl.dsp.window.cycle_next()")];}
      {_args = ["ALT + SHIFT + Tab" (lua "hl.dsp.window.cycle_next({ prev = true })")];}

      # Group management
      {_args = ["${mod} + G" (lua "hl.dsp.group.toggle()")];}
      {_args = ["${mod} + SHIFT + G" (lua "hl.dsp.window.move({ out_of_group = true })")];}
    ]
    ++ groupCycleBinds
    # Keyboard window resizing (repeatable when held)
    ++ mkDirectionalBinds {
      prefix = "${mod} + CTRL";
      buildAction = d: "hl.dsp.window.resize({ x = ${toString d.dx}, y = ${toString d.dy}, relative = true })";
      extra = {repeating = true;};
    }
    ++ [
      # Mouse dragging and resizing
      {_args = ["${mod} + mouse:272" (lua "hl.dsp.window.drag()") {mouse = true;}];}
      {_args = ["${mod} + mouse:273" (lua "hl.dsp.window.resize()") {mouse = true;}];}
    ];
}
