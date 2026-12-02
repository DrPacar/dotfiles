{lib}: let
  lua = lib.generators.mkLuaInline;
  luaFunc = func:
    lib.generators.mkLuaInline ''
      function()
        ${func}
      end
    '';
  mod = "SUPER";

  directions = [
    {
      key = "Left";
      vim = "H";
      dir = "l";
      dx = -25;
      dy = 0;
    }
    {
      key = "Right";
      vim = "L";
      dir = "r";
      dx = 25;
      dy = 0;
    }
    {
      key = "Up";
      vim = "K";
      dir = "u";
      dx = 0;
      dy = -25;
    }
    {
      key = "Down";
      vim = "J";
      dir = "d";
      dx = 0;
      dy = 25;
    }
  ];

  horizontalDirections = [
    {
      key = "Left";
      vim = "H";
      action = "prev";
    }
    {
      key = "Right";
      vim = "L";
      action = "next";
    }
  ];

  mkDirectionalBinds = {
    prefix ? mod,
    buildAction,
    extra ? {},
  }:
    lib.concatMap (
      d: let
        cmd = lua (buildAction d);
        tail = lib.optional (extra != {}) extra;
      in [
        {_args = ["${prefix} + ${d.key}" cmd] ++ tail;}
        {_args = ["${prefix} + ${d.vim}" cmd] ++ tail;}
      ]
    )
    directions;
in {
  inherit
    lua
    luaFunc
    mod
    directions
    horizontalDirections
    mkDirectionalBinds
    ;
}
