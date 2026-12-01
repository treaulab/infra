{ config, lib, pkgs, ... }:

{
  system.stateVersion = "27.05";

  # --- Boot & Hardware ---
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "ahci" "usbhid" "sd_mod" ];
  boot.kernelModules = [ "kvm-intel" ];
  fileSystems."/persist".neededForBoot = true;
  zramSwap.enable = true;
  services.fstrim.enable = true;

  # --- Networking (Static 192.168.10.76 on eno1 via DPI-bypass gateway .2) ---
  systemd.network.links."10-eno1" = {
    matchConfig.MACAddress = "9c:7b:ef:4d:12:54";
    linkConfig.Name = "eno1";
  };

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
      address = "192.168.10.2";
      interface = "eno1";
    };
    nameservers = [ "192.168.10.5" "1.1.1.1" ];
    firewall = {
      enable = true;
      trustedInterfaces = [ "tailscale0" "docker0" ];
      allowedTCPPorts = [
        22   # SSH
        80   # Classroom Docker CTFd
        443  # HTTPS
      ];
    };
  };

  # --- Secrets (sops-nix) ---
  sops = {
    defaultSopsFile = ./secrets.enc.yaml;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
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
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ0Lfftk6XQYEZ2NnC1ALEbwAj9y+stPNavhrFh4f4md"
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCxJIEf2DkNIvF9NyUBafrmehn9TGTkeEikJybbN6szxv+KwJ5uDEFFS+ybLUFrQEJXHi/Kd8X3r9NyzmkHZJq9nrT5T5rZypLIAupnN2+a17vMUAiXC6KJtmP7i6jc81w4DRJs7tEW+umr1nOoimBvkbSI4jgek0FZYBAT828S5FF37srYHQoSRlLJ4zz17VRmDPS032My/gKe16ONTpJdq1zxAdwTxyLX8iw8vhymdKqYxbil6xWTBY/7m0hpHxiLXZF+Q0KEg5+Yyb3f8gLmwh6nrHUHuJfxPuayrS+NGl7vF0AhYAtTtSHaPnBe5331dGL7eH1x1OGHp481u0v+GpyvTF5UQD5A8gcgxyNUCUWXP1mucy5wdfaUX0vpY+LdbvAVtEoivDQ26fxmqfp9a1PIW/K+XWR/EEyG47LRAHYub8MzfwcMgbcD8b2/4sB84ACNrM795fSuoB6RJlRudRheRwske9nPgViX/Po+7njnq18QP7WsNYQotTjk8GLEdiJ13B2gDnliDrGbOxDj4U9yBdIKsYar2tbb8j6G8FFfWPwqglORBJzgFhTrUVWc/28swTHnQ/p5l0cotATck7edzZQ8xgPo/2lkrKu2OzJm79eaByDLsip7wVruCqzIncnMEYB5ppu4GoXo8uaY6CkSz5MZFKahlM+CljgD1w=="
    ];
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
