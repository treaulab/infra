{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    "${modulesPath}/installer/sd-card/sd-image-aarch64.nix"
  ];

  system.stateVersion = "27.05";

  # --- Boot & SD Card Longevity ---
  boot.supportedFilesystems.zfs = lib.mkForce false;
  boot.tmp.useTmpfs = true;
  zramSwap.enable = true;

  fileSystems."/".options = [ "noatime" ];

  services.journald.settings.Journal = {
    Storage = "volatile";
    RuntimeMaxUse = "64M";
  };

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

  # --- Networking (systemd-networkd + Dell MAC spoof on bcmgenet) ---
  networking = {
    hostName = "femboi";
    useDHCP = false;
    useNetworkd = true;
    nftables.enable = true;
    firewall = {
      enable = true;
      allowedTCPPorts = [ 22 ];
    };
  };

  systemd.network.enable = true;

  systemd.network.links."10-lan" = {
    matchConfig = {
      Driver = "bcmgenet";
      Type = "ether";
    };
    linkConfig = {
      Name = "eth0";
      MACAddress = "d4:be:d9:4a:71:c2";
    };
  };

  systemd.network.networks."10-lan" = {
    matchConfig.Name = "eth0";
    address = [ "192.168.10.50/24" ];
    routes = [ { Gateway = "192.168.10.1"; } ];
    dns = [ "192.168.10.5" "1.1.1.1" ];
  };

  # --- Users & SSH ---
  users.mutableUsers = false;

  users.users.user = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1DPvhdKAa5lv7h28N63he3QDzplgzmRVhqtksMHqxT"
    ];
  };

  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
    };
  };

  environment.systemPackages = with pkgs; [
    vim
    git
    htop
    curl
  ];
}
