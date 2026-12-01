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

  # --- Users & SSH ---
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1DPvhdKAa5lv7h28N63he3QDzplgzmRVhqtksMHqxT trueking@latitude"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIABS8kNJwKI805uHlCzxrt4yoHU+9R/h1DjxZNxnPJhh"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ0Lfftk6XQYEZ2NnC1ALEbwAj9y+stPNavhrFh4f4md"
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCxJIEf2DkNIvF9NyUBafrmehn9TGTkeEikJybbN6szxv+KwJ5uDEFFS+ybLUFrQEJXHi/Kd8X3r9NyzmkHZJq9nrT5T5rZypLIAupnN2+a17vMUAiXC6KJtmP7i6jc81w4DRJs7tEW+umr1nOoimBvkbSI4jgek0FZYBAT828S5FF37srYHQoSRlLJ4zz17VRmDPS032My/gKe16ONTpJdq1zxAdwTxyLX8iw8vhymdKqYxbil6xWTBY/7m0hpHxiLXZF+Q0KEg5+Yyb3f8gLmwh6nrHUHuJfxPuayrS+NGl7vF0AhYAtTtSHaPnBe5331dGL7eH1x1OGHp481u0v+GpyvTF5UQD5A8gcgxyNUCUWXP1mucy5wdfaUX0vpY+LdbvAVtEoivDQ26fxmqfp9a1PIW/K+XWR/EEyG47LRAHYub8MzfwcMgbcD8b2/4sB84ACNrM795fSuoB6RJlRudRheRwske9nPgViX/Po+7njnq18QP7WsNYQotTjk8GLEdiJ13B2gDnliDrGbOxDj4U9yBdIKsYar2tbb8j6G8FFfWPwqglORBJzgFhTrUVWc/28swTHnQ/p5l0cotATck7edzZQ8xgPo/2lkrKu2OzJm79eaByDLsip7wVruCqzIncnMEYB5ppu4GoXo8uaY6CkSz5MZFKahlM+CljgD1w== duckling\\tjazaeri@CV11"
  ];

  users.users.admin = {
    isNormalUser = true;
    extraGroups = [ "wheel" "docker" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1DPvhdKAa5lv7h28N63he3QDzplgzmRVhqtksMHqxT trueking@latitude"
    ];
  };
  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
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
