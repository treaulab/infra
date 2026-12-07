# Operator entry point. Run `just --list`.
set shell := ["bash", "-uc"]

_default:
    @just --list

# Display fleet inventory hierarchy and capability tiers.
matrix:
    #!/usr/bin/env bash
    set -euo pipefail
    cd fleet
    echo "=== Inventory Hierarchy ==="
    ansible-inventory -i inventory/prod.yml --graph
    echo ""
    echo "=== Fleet Capability Matrix ==="
    printf "%-18s %-6s %-9s %-9s %-8s %-10s %-12s %-6s\n" "Host" "UFW" "Fail2ban" "SSH-Hard" "Docker" "ByeDPI" "K3s" "PVE"
    printf "%-18s %-6s %-9s %-9s %-8s %-10s %-12s %-6s\n" "------------------" "------" "---------" "---------" "--------" "----------" "------------" "------"
    for host in $(ansible all -i inventory/prod.yml --list-hosts 2>/dev/null | tail -n +2 | tr -d ' '); do
      vars=$(ansible-inventory -i inventory/prod.yml --host "$host" 2>/dev/null)
      ufw=$(echo "$vars" | jq -r 'if .enable_ufw == true then "ON" else "OFF" end')
      f2b=$(echo "$vars" | jq -r 'if .enable_fail2ban == true then "ON" else "OFF" end')
      ssh_h=$(echo "$vars" | jq -r 'if .enable_ssh_hardening == true then "ON" else "OFF" end')
      byedpi=$(echo "$vars" | jq -r 'if .enable_byedpi == true then "ON" else "OFF" end')
      k3s=$(echo "$vars" | jq -r 'if .enable_k3s == true then (.k3s_role // "ON") else "OFF" end')
      docker=$(echo "$vars" | jq -r 'if .enable_docker == false then "OFF" else "ON" end')
      pve=$(echo "$vars" | jq -r 'if .enable_proxmox_host == true then "ON" else "OFF" end')
      printf "%-18s %-6s %-9s %-9s %-8s %-10s %-12s %-6s\n" "$host" "$ufw" "$f2b" "$ssh_h" "$docker" "$byedpi" "$k3s" "$pve"
    done

# Install/verify local tooling and Ansible collections.
setup:
    #!/usr/bin/env bash
    set -euo pipefail
    for c in git just tofu ssh rsync docker direnv; do
      command -v "$c" >/dev/null || { echo "missing: $c" >&2; exit 1; }
    done
    command -v ansible-playbook >/dev/null || { echo "missing: ansible-playbook (NixOS: nix-shell -p ansible)" >&2; exit 1; }
    ansible-galaxy collection install -r fleet/requirements.yml
    if command -v pre-commit >/dev/null 2>&1; then
      pre-commit install
    fi
    echo "OK. Next: cp fleet/inventory/prod.yml.example fleet/inventory/prod.yml"
    echo "            cp .envrc.example .envrc && chmod 600 .envrc && direnv allow ."

# Lint fleet Ansible playbooks (requires ansible-lint).
fleet-check:
    cd fleet && ansible-lint playbooks

# Plan one OpenTofu root: azure, cloudflare, github, proxmox, or tailscale.
plan root="azure":
    #!/usr/bin/env bash
    set -euo pipefail
    case "{{root}}" in
      azure|cloudflare|github|tailscale|proxmox)
        cd "platform/{{root}}"
        tofu init
        tofu plan
        ;;
      *)
        echo "unknown root: {{root}} (use azure|cloudflare|github|proxmox|tailscale)" >&2
        exit 2
        ;;
    esac

# Plan every OpenTofu root in sequence.
plan-all:
    #!/usr/bin/env bash
    set -euo pipefail
    for r in azure cloudflare github tailscale proxmox; do
      echo "== plan $r"
      just plan "$r"
    done

# Format OpenTofu files.
fmt:
    tofu fmt -recursive platform

# Validate configs without touching any infrastructure.
check:
    #!/usr/bin/env bash
    set -euo pipefail
    tofu fmt -check -recursive platform
    for r in azure cloudflare github tailscale proxmox; do
      echo "== validate $r"
      (cd "platform/$r" && tofu init -backend=false >/dev/null && tofu validate)
    done
    echo "== caddy validate"
    if docker compose version >/dev/null 2>&1; then
      (cd stacks/edge/caddy && docker compose config >/dev/null)
    elif command -v docker-compose >/dev/null 2>&1; then
      (cd stacks/edge/caddy && docker-compose config >/dev/null)
    else
      echo "ERROR: docker compose plugin (or docker-compose) is required" >&2
      exit 1
    fi
    caddy_env=stacks/edge/caddy/.env
    [[ -f "$caddy_env" ]] || caddy_env=stacks/edge/caddy/.env.example
    docker run --rm --network none --entrypoint caddy \
      --env-file "$caddy_env" \
      -v "$PWD/stacks/edge/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" \
      docker.io/library/caddy:2.11 validate --config /etc/caddy/Caddyfile
    git diff --check
    echo "OK"

# Full fleet convergence: OS baseline → compose stacks → k3s (site.yml).
# Scope to a single host or group with node=<name>.
converge node="all":
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{node}}"
    target="${target#node=}"
    cd fleet
    ansible-playbook -i inventory/prod.yml playbooks/site.yml --limit "$target"
    cd ..
    mkdir -p .kube
    for kf in ".kube/k3s-$target.yaml" ".kube/k3s.yaml"; do
      if [ -f "$kf" ]; then
        host_ip=$(cd fleet && ansible-inventory -i inventory/prod.yml --host "mercury" 2>/dev/null | jq -r '.ansible_host // empty')
        if [ -n "$host_ip" ]; then
          sed -i "s/127.0.0.1/$host_ip/g" "$kf"
        fi
        echo "Kubeconfig ready: KUBECONFIG=$kf kubectl get nodes"
      fi
    done

# Converge Proxmox VE hypervisor host (runs host.yml scoped to hypervisors group).
converge-pve:
    #!/usr/bin/env bash
    set -euo pipefail
    cd fleet
    ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit hypervisors

# Converge Transparent DPI bypass gateway (Ubuntu Minimal).
gateway *args="":
    cd fleet && ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit gateway {{args}}

# Converge K3s cluster nodes (runs host.yml scoped to cluster group).
k3s node="cluster" *args="":
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{node}}"
    target="${target#node=}"
    cd fleet
    ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit "$target" {{args}}
    cd ..
    mkdir -p .kube
    server_host="$target"
    if [ "$server_host" = "cluster" ] || [ "$server_host" = "all" ]; then
      server_host="mercury"
    fi
    for kf in ".kube/k3s-$target.yaml" ".kube/k3s.yaml"; do
      if [ -f "$kf" ]; then
        host_ip=$(cd fleet && ansible-inventory -i inventory/prod.yml --host "$server_host" 2>/dev/null | jq -r '.ansible_host // empty')
        if [ -n "$host_ip" ]; then
          sed -i "s/127.0.0.1/$host_ip/g" "$kf"
        fi
        echo "Kubeconfig ready: KUBECONFIG=$kf kubectl get nodes"
      fi
    done

# Ping hosts across any inventory group (default: untrusted).
ping group="untrusted":
    cd fleet && ansible "{{group}}" -i inventory/prod.yml -m ping -e ansible_become=false

# Converge untrusted compute workstations (Docker, packages, Tailscale; UFW disabled).
untrusted *args="":
    cd fleet && ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit untrusted {{args}}

# Converge only UFW firewall rules on one host or group (default: all).
ufw node="all":
    cd fleet && ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit "{{node}}" --tags firewall

# Converge only Tailscale on one host or group (default: all).
ts node="all":
    cd fleet && ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit "{{node}}" --tags tailscale

# Converge ByeDPI transparent & SOCKS5 proxy on a host (default: untrusted).
byedpi node="untrusted":
    cd fleet && ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit "{{node}}" --tags byedpi

# Converge Wi-Fi Access Point on raspi (or specified node).
ap node="raspi" *args="":
    cd fleet && ansible-playbook -i inventory/prod.yml playbooks/host.yml --limit "{{node}}" {{args}}

# Run kubectl against the main homelab cluster.
k *args:
    #!/usr/bin/env bash
    set -euo pipefail
    cfg=""
    for candidate in .kube/k3s.yaml .kube/k3s-main.yaml .kube/k3s-mercury.yaml; do
      if [ -f "$candidate" ]; then cfg="$candidate"; break; fi
    done
    if [ -z "$cfg" ]; then
      echo "ERROR: kubeconfig for main cluster not found in .kube/." >&2
      exit 1
    fi
    KUBECONFIG="$cfg" kubectl {{args}}

# Run kubectl against the standalone minecraft cluster.
k-mc *args:
    #!/usr/bin/env bash
    set -euo pipefail
    cfg=".kube/k3s-minecraft.yaml"
    if [ ! -f "$cfg" ]; then
      echo "ERROR: $cfg not found in .kube/." >&2
      exit 1
    fi
    KUBECONFIG="$cfg" kubectl {{args}}

# Run helm against the main homelab cluster.
helm *args:
    #!/usr/bin/env bash
    set -euo pipefail
    cfg=""
    for candidate in .kube/k3s.yaml .kube/k3s-main.yaml .kube/k3s-mercury.yaml; do
      if [ -f "$candidate" ]; then cfg="$candidate"; break; fi
    done
    if [ -z "$cfg" ]; then
      echo "ERROR: kubeconfig for main cluster not found in .kube/." >&2
      exit 1
    fi
    KUBECONFIG="$cfg" helm {{args}}

# Run helm against the standalone minecraft cluster.
helm-mc *args:
    #!/usr/bin/env bash
    set -euo pipefail
    cfg=".kube/k3s-minecraft.yaml"
    if [ ! -f "$cfg" ]; then
      echo "ERROR: $cfg not found in .kube/." >&2
      exit 1
    fi
    KUBECONFIG="$cfg" helm {{args}}

# Apply manifests for a cluster (default: main).
k-apply cluster="main":
    #!/usr/bin/env bash
    set -euo pipefail
    c="{{cluster}}"
    [[ "$c" == "mc" ]] && c="minecraft"
    cfg=".kube/k3s-${c}.yaml"
    if [ ! -f "$cfg" ] && [ "$c" = "main" ]; then
      for candidate in .kube/k3s.yaml .kube/k3s-mercury.yaml; do
        if [ -f "$candidate" ]; then cfg="$candidate"; break; fi
      done
    fi
    if [ ! -f "$cfg" ]; then
      echo "ERROR: kubeconfig '$cfg' not found." >&2
      exit 1
    fi
    for f in "kubernetes/${c}/manifests"/*.yaml "kubernetes/${c}/manifests"/*.yml; do
      [ -e "$f" ] || continue
      if [[ "$f" == *.enc.yaml || "$f" == *.enc.yml ]]; then
        sops -d "$f" | KUBECONFIG="$PWD/$cfg" kubectl apply -f -
      else
        KUBECONFIG="$PWD/$cfg" kubectl apply -f "$f"
      fi
    done

# Run helmfile against a cluster (default: main).
k-helmfile cluster="main" *args="apply":
    #!/usr/bin/env bash
    set -euo pipefail
    c="{{cluster}}"
    [[ "$c" == "mc" ]] && c="minecraft"
    cfg=".kube/k3s-${c}.yaml"
    if [ ! -f "$cfg" ] && [ "$c" = "main" ]; then
      for candidate in .kube/k3s.yaml .kube/k3s-mercury.yaml; do
        if [ -f "$candidate" ]; then cfg="$candidate"; break; fi
      done
    fi
    if [ ! -f "$cfg" ]; then
      echo "ERROR: kubeconfig '$cfg' not found." >&2
      exit 1
    fi
    KUBECONFIG="$PWD/$cfg" helmfile --kubeconfig "$PWD/$cfg" -f "kubernetes/${c}/helmfile.yaml" {{args}}

# Preview diff of all Helm releases against a live cluster (default: main).
k-diff cluster="main":
    @just k-helmfile {{cluster}} diff

# Full convergence for a cluster: Helmfile charts → wait for webhook → apply manifests (default: main).
k-sync cluster="main":
    #!/usr/bin/env bash
    set -euo pipefail
    c="{{cluster}}"
    [[ "$c" == "mc" ]] && c="minecraft"
    cfg=".kube/k3s-${c}.yaml"
    if [ ! -f "$cfg" ] && [ "$c" = "main" ]; then
      for candidate in .kube/k3s.yaml .kube/k3s-mercury.yaml; do
        if [ -f "$candidate" ]; then cfg="$candidate"; break; fi
      done
    fi
    if [ ! -f "$cfg" ]; then
      echo "ERROR: kubeconfig '$cfg' not found." >&2
      exit 1
    fi
    KUBECONFIG="$PWD/$cfg" helmfile --kubeconfig "$PWD/$cfg" -f "kubernetes/${c}/helmfile.yaml" apply
    KUBECONFIG="$PWD/$cfg" kubectl wait --namespace metallb-system --for=condition=ready pod --selector=app.kubernetes.io/component=controller --timeout=90s
    for f in "kubernetes/${c}/manifests"/*.yaml "kubernetes/${c}/manifests"/*.yml; do
      [ -e "$f" ] || continue
      if [[ "$f" == *.enc.yaml || "$f" == *.enc.yml ]]; then
        sops -d "$f" | KUBECONFIG="$PWD/$cfg" kubectl apply -f -
      else
        KUBECONFIG="$PWD/$cfg" kubectl apply -f "$f"
      fi
    done

# Convenience alias: full convergence specifically for minecraft cluster.
k-mc-sync:
    @just k-sync minecraft

# Sync all classroom lab monitors into Uptime Kuma SQLite database.
kuma-sync:
    python3 tools/sync-kuma-lab.py
    kubectl --kubeconfig .kube/k3s.yaml rollout restart deploy/uptime-kuma

# Sync classroom DNS zones and records to MamaDuck Active Directory.
dns-sync:
    python3 tools/sync-ad-dns.py

# Deploy Caddy + static website to the Azure VPS.
deploy-public env="prod":
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p logs
    cd fleet
    ANSIBLE_LOG_PATH="../logs/deploy-public-{{env}}-$(date +%Y%m%d-%H%M%S).log" \
      ansible-playbook -i "inventory/{{env}}.yml" playbooks/compose.yml --limit edge

# Deploy Docker Compose stack(s) to a host under /opt/stacks/<stack>.
# Runs inventory-declared compose_stacks for the host by default.
# Pass stack= and src= for an ad-hoc one-off deployment.
deploy-compose host stack="" src="":
    #!/usr/bin/env bash
    set -euo pipefail
    extra=""
    [[ -n "{{stack}}" ]] && extra="$extra -e adhoc_stack_name={{stack}}"
    [[ -n "{{src}}" ]]   && extra="$extra -e adhoc_stack_src={{src}}"
    cd fleet && ansible-playbook -i inventory/prod.yml playbooks/compose.yml \
      -e "target={{host}}" $extra

# Pin a tailnet-runner spoke to a hub SHA.
bump-spoke repo sha:
    tools/bump-spoke.sh "{{repo}}" "{{sha}}"

# Dispatch a tailnet runner and SSH in.
gh-shell tenant="t1":
    tools/gh-shell.sh "{{tenant}}"

# Guard against accidentally tracking plaintext local credentials.
secrets-check:
    #!/usr/bin/env bash
    set -euo pipefail
    if git ls-files | grep -E '(^|/)\.env(rc)?$'; then
      echo "ERROR: a plaintext .env/.envrc is tracked; remove it from git." >&2
      exit 1
    fi
    git check-ignore -q stacks/edge/caddy/.env
    if [ -e .envrc ]; then
      git check-ignore -q .envrc
    fi
    echo "OK: secrets paths are ignored and no .env/.envrc is tracked."

# Deploy a NixOS configuration over SSH (builds on target by default for aarch64 hosts).
nix-switch host target="user@192.168.10.50":
    nixos-rebuild switch --flake ./nix#{{host}} --target-host {{target}} --build-host {{target}} --sudo

# Build a NixOS SD card image (.img.zst) for an aarch64 host (uses remote builder if local lacks binfmt).
nix-sd-image host="femboi" builder="":
    #!/usr/bin/env bash
    set -euo pipefail
    opts=(--extra-experimental-features "nix-command flakes")
    if [ -n "{{builder}}" ]; then
      opts+=(--eval-store auto --store "ssh-ng://{{builder}}")
    fi
    nix build "${opts[@]}" "./nix#nixosConfigurations.{{host}}.config.system.build.sdImage"
