{ lib, nixos-raspberrypi, ... }:

{
  imports = [
    nixos-raspberrypi.nixosModules.raspberry-pi-5.base
    nixos-raspberrypi.nixosModules.raspberry-pi-5.wireless
    ../../modules/base.nix
    ../../modules/dev-toolkit.nix
    ../../modules/ai-clis.nix
    ../../modules/auto-upgrade.nix
  ];

  networking.hostName = "heron";
  nixpkgs.hostPlatform = "aarch64-linux";

  boot.loader.raspberry-pi = {
    bootloader = "kernel";
    configurationLimit = 2;
  };

  hardware.raspberry-pi.wireless.brcmfmac-options.enable = true;

  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  fileSystems = {
    "/boot/firmware" = {
      device = lib.mkDefault "/dev/disk/by-label/FIRMWARE";
      fsType = lib.mkDefault "vfat";
      options = lib.mkDefault [
        "noatime"
        "noauto"
        "x-systemd.automount"
        "x-systemd.idle-timeout=1min"
      ];
    };
    "/" = {
      device = lib.mkDefault "/dev/disk/by-label/NIXOS_SD";
      fsType = lib.mkDefault "ext4";
      options = lib.mkDefault [ "noatime" ];
    };
  };

  automata.autoUpgrade = {
    enable = true;
    flake = "github:jamesaorson/automata#heron";
  };

  system.stateVersion = "26.11";
}
