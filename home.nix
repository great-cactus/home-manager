{ config, pkgs, lib, username, homeDirectory, ... }:
{
  home.username = username;
  home.homeDirectory = homeDirectory;
  home.stateVersion = "24.11";

  programs.home-manager.enable = true;

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.git = {
    settings = {
      core.quotepath = false;
    };
  };

  imports = [
    ./modules/zsh
    ./modules/neovim
    ./modules/claude
    ./modules/wezterm
    ./modules/python
  ];

  home.packages = with pkgs; [
    corefonts
    gh
    uv
    fzf
    cargo
    nodejs_24
    ripgrep
    # twopi renders :ObsidianGraph in Neovim
    graphviz
    trash-cli
    llama-cpp
    claude-code
    julia-bin
    # Lean toolchain manager; picks the version from each project's lean-toolchain
    elan
    ffmpeg
    cmake
    gnumake
    ninja
    evince
    librsvg
    fd
    wl-clipboard
    # gcc と gfortran は bin/cc 等を共有するため、gcc を優先させて衝突を回避する
    (lib.hiPrio gcc)
    gfortran
  ];

  # import-env.sh を ~/.local/bin に配置
  home.file.".local/bin/import-env.sh" = {
    source = ./scripts/import-env.sh;
    executable = true;
  };

  # WezTerm terminfo (SSH経由でもundercurl/色付き下線を有効にする)
  home.file.".terminfo/w/wezterm".source =
    "${pkgs.wezterm.terminfo}/share/terminfo/w/wezterm";

  home.sessionVariables = {
    EDITOR = "nvim";
    LANGUAGE = "en_US.UTF-8";
    LC_ALL = "en_US.UTF-8";
    LANG = "ja_JP.UTF-8";
  };

  home.file.".config/fontconfig/conf.d/10-nix-fonts.conf".text = ''
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "fonts.dtd">
    <fontconfig>
      <dir>${config.home.homeDirectory}/.nix-profile/share/fonts</dir>
    </fontconfig>
  '';

  home.activation.createSkkDirs = lib.hm.dag.entryAfter ["writeBoundary"] ''
    mkdir -p "${config.home.homeDirectory}/.cache/skk"
    mkdir -p "${config.home.homeDirectory}/.skk"
  '';

  # WSLg が PulseAudio を提供するため、systemd の pulseaudio サービスをマスクする
  home.activation.maskPulseaudioForWSLg = lib.hm.dag.entryAfter ["writeBoundary"] ''
    if [ -e /mnt/wslg ]; then
      $DRY_RUN_CMD systemctl --user mask pulseaudio.service pulseaudio.socket 2>/dev/null || true
    fi
  '';
}
