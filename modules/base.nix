{ lib, pkgs, ... }:

{
  time.timeZone = lib.mkDefault "America/Los_Angeles";
  i18n.defaultLocale = "en_US.UTF-8";

  nixpkgs.config.allowUnfree = true;

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = true;
      trusted-users = [
        "root"
        "@wheel"
      ];
    };
    gc = {
      automatic = true;
      dates = "daily";
      options = "--delete-older-than 3d";
    };
  };

  services = {
    journald.extraConfig = ''
      SystemMaxUse=500M
    '';

    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };

    avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
      publish = {
        enable = true;
        addresses = true;
        workstation = true;
      };
    };

    envfs.enable = true;
  };

  networking.networkmanager.enable = true;

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ 22 ];
  };

  # Import a headless Wi-Fi profile dropped onto the FAT32 boot partition.
  # Do not use ConditionPathExists because /boot/firmware is automounted on access.
  systemd.services.wifi-bootstrap = {
    description = "Import NetworkManager Wi-Fi profile from /boot/firmware";
    after = [ "local-fs.target" ];
    before = [ "NetworkManager.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.coreutils ];
    script = ''
      if [ -f /boot/firmware/wifi.nmconnection ]; then
        install -D -m 0600 -o root -g root \
          /boot/firmware/wifi.nmconnection \
          /etc/NetworkManager/system-connections/wifi.nmconnection
        rm -f /boot/firmware/wifi.nmconnection
      fi
    '';
  };

  users.users.james = {
    isNormalUser = true;
    shell = pkgs.zsh;
    linger = true;
    extraGroups = [
      "wheel"
      "docker"
      "networkmanager"
      "dialout"
      "video"
      "audio"
    ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGPPRY88WxQZ28HrqH7kmela2HoFvqWRuuZ5QB36n1Au"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHquNmw2x/XP5xwALbxFFWB1Ex3Vm6dWtmdxExg7TDob"
    ];
  };

  security.sudo.wheelNeedsPassword = false;

  programs = {
    zsh.enable = true;
    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };

    nix-ld = {
      enable = true;
      libraries = with pkgs; [
        stdenv.cc.cc.lib
        zlib
        openssl
        curl
        icu
        libunwind
        fontconfig
        freetype
        glib
        nss
        nspr
        alsa-lib
        wayland
        libxkbcommon
        libdrm
        mesa
        libGL
        libGLU
        vulkan-loader
        dbus
        pipewire
        libpulseaudio
      ];
    };
  };

  virtualisation.docker = {
    enable = true;
    autoPrune = {
      enable = true;
      dates = "daily";
      # Unused containers and images only, by creation date. Volumes are kept.
      flags = [
        "--all"
        "--filter=until=72h"
      ];
    };
  };

  environment.systemPackages = with pkgs; [
    git
    gh
    git-lfs
    curl
    wget
    jq
    yq-go
    ripgrep
    fd
    fzf
    bat
    eza
    tree
    htop
    btop
    tmux
    neovim
    vim
    zsh
    unzip
    zip
    xz
    zstd
    gzip
    gnutar
    rsync
    openssh
    gnupg
    openssl
    file
    which
    lsof
    strace
    pciutils
    usbutils
    dnsutils
    iproute2
    netcat-gnu
    socat
    tcpdump
    sqlite
    gnumake
    patch
    diffutils
    bc
    procps
    util-linux
  ];
}
