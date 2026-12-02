{...}: let
  internalDisplay = "desc:California Institute of Technology 0x1425";
in {
  displays = {
    monitors = [
      {
        output = internalDisplay;
        mode = "1920x1200@60";
        position = "0x0";
        scale = 1;
      }
      {
        output = "";
        mode = "preferred";
        position = "auto";
        scale = 1;
      }
    ];

    workspaces = [
      {
        workspace = "1";
        monitor = internalDisplay;
        default = true;
      }
    ];
  };
}
