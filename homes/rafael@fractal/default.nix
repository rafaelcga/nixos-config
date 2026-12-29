{
  imports = [ ./easyeffects.nix ];

  modules.home-manager = {
    # Apps
    firefox.enable = true;
    ghostty.enable = true;
    yt-dlp.enable = true;
    zed-editor.enable = true;
    # Services
    easyeffects.enable = true;
  };
}
