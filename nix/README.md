# NixOS Configurations (`nix/`)

Declarative NixOS + `disko` host configurations deployed via `nixos-anywhere`.

## Hosts

- **`minecraft` hypervisor** (`192.168.10.75` via `br0` + `192.168.10.2` gateway, UEFI, `/dev/nvme0n1` 954 GB Btrfs): Private NixOS hypervisor (`SSH` for `admin`, `Incus`, `Tailscale` `tag:untrusted`, `sops-nix`) hosting the `minecraft` Ubuntu 26.04 KVM VM at `192.168.10.76` (Docker CTFd).
- **`femboi`** (`192.168.10.50` via `eth0` + `192.168.10.1` gateway, Dell MAC spoof `d4:be:d9:4a:71:c2`, Raspberry Pi 4 Model B `aarch64`, `/dev/mmcblk0p2` 15 GB ext4): Bare-bones NixOS node (`SSH` for `user`, `nftables`, `zramSwap`, volatile `journald`). Update with `just nix-switch femboi user@192.168.10.50`.

## Safe Deployment Workflow (`minecraft`)

1. **Back up the live classroom Docker CTFd (`/home/minecraft/CTFd`) first** (compose files, MariaDB dump, `.data/CTFd/uploads`) off-box to MAMADUCK (`E:\Backups`).
2. **Test in a local QEMU VM** before touching the hypervisor:
   ```bash
   nix run github:nix-community/nixos-anywhere -- --vm-test --flake ./nix#minecraft
   ```
3. **Deploy over SSH** *(wipes `/dev/nvme0n1` cleanly via `disko` into Btrfs subvolumes, installs `minecraft`'s dedicated SSH host key for `sops-nix`, and uses `root@` for initial `kexec`)*:
   ```bash
   git add nix/
   extra=$(mktemp -d)
   install -Dm600 ~/Safe/keys/minecraft_ssh_host_ed25519_key "$extra/etc/ssh/ssh_host_ed25519_key"
   install -Dm644 ~/Safe/keys/minecraft_ssh_host_ed25519_key.pub "$extra/etc/ssh/ssh_host_ed25519_key.pub"
   nix run github:nix-community/nixos-anywhere -- --extra-files "$extra" --flake ./nix#minecraft root@192.168.10.75
   rm -rf "$extra"
   ```
4. **Restore `/home/minecraft/CTFd`** inside the `192.168.10.76` Ubuntu VM and start it with `docker compose up -d`, then `sudo tailscale up` on the hypervisor.
5. **Day-to-day hypervisor updates** afterward:
   ```bash
   nixos-rebuild switch --flake ./nix#minecraft --target-host admin@192.168.10.75 --sudo
   ```
