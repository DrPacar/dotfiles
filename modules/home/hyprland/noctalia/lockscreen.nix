{...}: {
  programs.noctalia.settings.lockscreen = {
    enabled = true;
    blurred_desktop = false;
    blur_intensity = 0.45;
    tint_intensity = 0.25;
    transition = ["fade" "zoom"];
    transition_duration = 1000.0;
    edge_smoothness = 0.4;
    grace_period_seconds = 5;
  };
}
