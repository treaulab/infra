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

  # --- Networking (Linux bridge br0 on eno1; .75 hypervisor, .76 reserved for Ubuntu VM) ---
  systemd.network.links."10-eno1" = {
    matchConfig.MACAddress = "9c:7b:ef:4d:12:54";
    linkConfig.Name = "eno1";
  };

  networking = {
    hostName = "minecraft";
    useDHCP = false;
    usePredictableInterfaceNames = true;
    nftables.enable = true;
    bridges.br0.interfaces = [ "eno1" ];
    interfaces.br0.ipv4.addresses = [
      {
        address = "192.168.10.75";
        prefixLength = 24;
      }
    ];
    defaultGateway = {
      address = "192.168.10.2";
      interface = "br0";
    };
    nameservers = [ "192.168.10.5" "1.1.1.1" ];
    firewall = {
      enable = true;
      trustedInterfaces = [ "tailscale0" "docker0" "incusbr0" ];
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
    extraGroups = [ "wheel" "docker" "incus-admin" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1DPvhdKAa5lv7h28N63he3QDzplgzmRVhqtksMHqxT"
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

  virtualisation.incus = {
    enable = true;
    preseed = {
      storage_pools = [
        {
          name = "default";
          driver = "btrfs";
          config = {
            source = "/var/lib/incus/storage-pools/default";
          };
        }
      ];
      profiles = [
        {
          name = "default";
          devices = {
            root = {
              path = "/";
              pool = "default";
              type = "disk";
            };
            eth0 = {
              name = "eth0";
              nictype = "bridged";
              parent = "br0";
              type = "nic";
            };
          };
        }
      ];
    };
  };

  # Declarative Ubuntu 26.04 KVM VM ("minecraft" at 192.168.10.76)
  systemd.services.incus-vm-minecraft = {
    description = "Declarative Incus Ubuntu 26.04 VM (minecraft)";
    after = [ "incus.service" "incus-preseed.service" "sops-install-secrets.service" ];
    requires = [ "incus.service" "incus-preseed.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ config.virtualisation.incus.package pkgs.coreutils ];
    script = ''
      set -euo pipefail
      if ! incus info minecraft >/dev/null 2>&1; then
        incus init images:ubuntu/26.04/cloud minecraft --vm
        incus config device override minecraft root size=250GiB
      fi

      SITS_HASH="$(cat ${config.sops.secrets."sits-password-hash".path})"
      MC_HASH="$(cat ${config.sops.secrets."minecraft-password-hash".path})"

      incus config set minecraft \
        limits.cpu=6 \
        limits.memory=32GiB \
        boot.autostart=true \
        raw.qemu='-cpu host,kvm=off,-hypervisor -smbios type=0,vendor="HP",version="U47",date="05/12/2025" -smbios type=1,manufacturer="HP",product="ProLiant DL360 Gen10",version="1.0"'

      NETCFG="$(cat <<'EOF'
      version: 2
      ethernets:
        lan:
          match:
            name: "en*"
          addresses:
            - 192.168.10.76/24
          routes:
            - to: default
              via: 192.168.10.2
          nameservers:
            addresses: [192.168.10.5, 1.1.1.1]
      EOF
      )"
      incus config set minecraft cloud-init.network-config="$NETCFG"

      USERDATA="$(cat <<EOF
      #cloud-config
      hostname: minecraft
      fqdn: minecraft
      manage_etc_hosts: true
      package_update: true
      packages:
        - openssh-server
        - docker.io
        - docker-compose-v2
        - git
        - htop
        - tmux
        - curl
        - jq
        - vim
      users:
        - name: admin
          groups: sudo, docker
          shell: /bin/bash
          sudo: ALL=(ALL) NOPASSWD:ALL
          ssh_authorized_keys:
            - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1DPvhdKAa5lv7h28N63he3QDzplgzmRVhqtksMHqxT
        - name: minecraft
          groups: sudo, docker
          shell: /bin/bash
          sudo: ALL=(ALL) NOPASSWD:ALL
          lock_passwd: false
          passwd: $MC_HASH
          ssh_authorized_keys:
            - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ0Lfftk6XQYEZ2NnC1ALEbwAj9y+stPNavhrFh4f4md
            - ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCxJIEf2DkNIvF9NyUBafrmehn9TGTkeEikJybbN6szxv+KwJ5uDEFFS+ybLUFrQEJXHi/Kd8X3r9NyzmkHZJq9nrT5T5rZypLIAupnN2+a17vMUAiXC6KJtmP7i6jc81w4DRJs7tEW+umr1nOoimBvkbSI4jgek0FZYBAT828S5FF37srYHQoSRlLJ4zz17VRmDPS032My/gKe16ONTpJdq1zxAdwTxyLX8iw8vhymdKqYxbil6xWTBY/7m0hpHxiLXZF+Q0KEg5+Yyb3f8gLmwh6nrHUHuJfxPuayrS+NGl7vF0AhYAtTtSHaPnBe5331dGL7eH1x1OGHp481u0v+GpyvTF5UQD5A8gcgxyNUCUWXP1mucy5wdfaUX0vpY+LdbvAVtEoivDQ26fxmqfp9a1PIW/K+XWR/EEyG47LRAHYub8MzfwcMgbcD8b2/4sB84ACNrM795fSuoB6RJlRudRheRwske9nPgViX/Po+7njnq18QP7WsNYQotTjk8GLEdiJ13B2gDnliDrGbOxDj4U9yBdIKsYar2tbb8j6G8FFfWPwqglORBJzgFhTrUVWc/28swTHnQ/p5l0cotATck7edzZQ8xgPo/2lkrKu2OzJm79eaByDLsip7wVruCqzIncnMEYB5ppu4GoXo8uaY6CkSz5MZFKahlM+CljgD1w==
        - name: sits
          groups: sudo
          shell: /bin/bash
          sudo: ALL=(ALL) NOPASSWD:ALL
          lock_passwd: false
          passwd: $SITS_HASH
      write_files:
        - path: /etc/ssh/sshd_config.d/01-minecraft.conf
          permissions: "0644"
          content: |
            PermitRootLogin no
            PasswordAuthentication no
            Match Address 192.168.10.0/24
              PasswordAuthentication yes
      runcmd:
        - systemctl enable --now docker
        - systemctl restart ssh || systemctl restart sshd
      EOF
      )"
      incus config set minecraft cloud-init.user-data="$USERDATA"

      if [ "$(incus list -c s --format csv minecraft)" != "RUNNING" ]; then
        incus start minecraft
      fi
    '';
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

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "root" "@wheel" ];
  };
}
