{ config, lib, pkgs, ... }:

{
  system.stateVersion = "25.05";

  # --- Boot & Hardware ---
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "ahci" "usbhid" "sd_mod" ];
  boot.kernelModules = [ "kvm-intel" ];

  # --- Networking (Static 192.168.10.76 on eno1) ---
  networking = {
    hostName = "minecraft";
    useDHCP = false;
    usePredictableInterfaceNames = true;
    interfaces.eno1.ipv4.addresses = [
      {
        address = "192.168.10.76";
        prefixLength = 24;
      }
    ];
    defaultGateway = {
      address = "192.168.10.1";
      interface = "eno1";
    };
    nameservers = [ "192.168.10.5" "1.1.1.1" ];
    firewall = {
      enable = true;
      trustedInterfaces = [ "tailscale0" "docker0" "cni0" "flannel.1" ];
      allowedTCPPorts = [
        22    # SSH
        80    # Classroom Docker CTFd
        443   # HTTPS
        6443  # K3s API
      ];
      allowedUDPPorts = [
        8472  # Flannel VXLAN
      ];
    };
  };

  # --- Secrets (sops-nix) ---
  sops = {
    defaultSopsFile = ./secrets.enc.yaml;
    age.keyFile = "/var/lib/sops-nix/key.txt";
    secrets."sits-password-hash".neededForUsers = true;
    secrets."minecraft-password-hash".neededForUsers = true;
  };

  # --- Users & SSH (No root SSH logins; LAN password auth for sits/minecraft) ---
  users.mutableUsers = false;

  users.users.admin = {
    isNormalUser = true;
    extraGroups = [ "wheel" "docker" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1DPvhdKAa5lv7h28N63he3QDzplgzmRVhqtksMHqxT trueking@latitude"
    ];
  };

  users.users.minecraft = {
    isNormalUser = true;
    extraGroups = [ "wheel" "docker" ];
    hashedPasswordFile = config.sops.secrets."minecraft-password-hash".path;
  };

  users.users.sits = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    hashedPasswordFile = config.sops.secrets."sits-password-hash".path;
  };

  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
    };
    extraConfig = ''
      Match Address 192.168.10.0/24
        PasswordAuthentication yes
    '';
  };

  # --- Core Services ---
  services.tailscale.enable = true;

  virtualisation.docker = {
    enable = true;
    autoPrune.enable = true;
  };

  services.k3s = {
    enable = true;
    role = "server";
    extraFlags = toString [
      "--write-kubeconfig-mode=0644"
      "--disable=traefik"
    ];
  };

  # --- Baseline Packages ---
  environment.systemPackages = with pkgs; [
    git
    htop
    tmux
    curl
    jq
    vim
  ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
}
