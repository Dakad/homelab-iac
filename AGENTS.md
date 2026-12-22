# AGENTS.md — homelab-iac

Minimal Ansible repo provisioning the homelab: a single managed Pi (`rasphermes`) and a two-Pi cluster (`rasphermes`, `raspshiva`). No per-host config management — the playbook only does bootstrap + maintenance (user, sudo, key, apt update, dist-upgrade). Targets: LAN `.home` domain on SSH port 22, `dietpi` is the `remote_user`, `ansible` is the script-created maintenance user.

Local dev-tooling hygiene (SSH key) is a **separate** concern from homelab provisioning: `playbooks/bootstrap_local.yml` targets `hosts: local` (per-device key) and never runs as part of `ansible:full`.

## Dev environment & run
- Inventory: `hosts.ini`; private key: `$HOME/.ssh/ansible.id_ed25519`. `ansible.cfg` shortcuts these (`ansible.cfg`).
- **Local bootstrap is per-device**: every device gets its own key. `mise run ansible:bootstrap:local` generates/keeps `$HOME/.ssh/ansible.id_ed25519` and installs the key onto the host. It does NOT rewrite any committed public key (there is none).
- Run: `mise run ansible:full` (standard), or `ansible-playbook common_playbook.yml --user dietpi --private-key=$HOME/.ssh/ansible.id_ed25519 -i ./hosts.ini` (manual).
- Host list / facts: `ansible all --list-hosts`; `ansible all -u ansible -m gather_facts` (pipe to `less`).
- Ad-hoc run: prefer the mise task `mise run ansible:shell <host> "<command>"`, which expands to `ansible <host> -u ansible -m shell -a "<command>"`. Both the host and the command are configurable (usage-spec, see `.mise.toml`). Raw ad-hoc: `ansible rasphermes -u ansible -m shell -a "uname -a"`; `ansible rasphermes -u ansible -m apt -a "upgrade=dist" --become --ask-become-pass`.

## Playbook acts (common_playbook.yml)
1. **bootstrap** (tag `bootstrap`): create user `ansible` (**password hash is hardcoded at line 13** — only runs once, no `changelog` guard, and it's committed to git; re-running rewrites it and locks anyone with a manual shell password), adds it to sudoers, grafts the controller's public key into authorized_keys.
2. **apt / pkg** (tag `apt,pkg`): install/upgrade `htop`.
3. **always**: `apt update` + `upgrade=dist`, autoremove/autoclean; `debug` dumps last log line to confirm success.

## Conventions
- `remote_user: dietpi` at playbook top; `become_user: ansible` inside the apt act.
- Host tags cluster under `rpis:children` (now only `rpi-clusters`); laptops were experimental — commented out under `[laptops]`.
- Python 3.13 here but this is Ansible-only; no manifests/tests/linting configured.
- Commit style is informal/playful (not strict Conventional Commits).

## Pitfalls
- **World-writable run dir**: Ansible warns from `mnt/Data/Workspace/...` and skips `./ansible.cfg` as config source. Remediation: `chmod g-wx $(pwd)`, or `export ANSIBLE_CONFIG=./ansible.cfg`.
- **`tags: always`** upgrade is unconditional — no `--skip-tags` off-ramp for the users group.
- **Bootstrap password is in git**: avoids re-running it once set.
- Don't edit the `.env` file (secret) by hand — it's loaded directly by the tooling.
- Targets must have the `ansible.id_ed25519.pub` key installed first (see README) or the bootstrap/authorized_key tasks fail.
- **Local bootstrap is per-device**: the old `.mise/tasks/play/bootstrap/local` script (which regenerated a key and rewrote the committed public key on every run) has been **replaced** by `playbooks/bootstrap_local.yml`. The committed public key has been removed entirely. `bootstrap_local.yml` only ensures `~/.ssh/ansible.id_ed25519` exists on THIS machine (no user creation, no `become`). Run with `LC_ALL=C.UTF-8 mise run ansible:bootstrap:local` on passwordless-sudo boxes.
- **k3s cluster facts are verified, don't re-derive**: main LAN is a flat 192.168.0.0/16 (gateway mymodem 192.168.1.1); control node `rpi-control-10` = 192.168.0.210 runs k3s v1.30.5 (~590d) with stale NotReady worker registrations (worker-11/12). Full facts + the Ethernet/B535 plan: `docs/k3s-cluster.md`; discovery log: `docs/network-map.md`.
- **The k3s control node's network was broken (no internet) — fixed 2026-12-22**: hand-rewrote `/etc/network/interfaces` on rpi-control-10 (wlan0 gateway → 192.168.1.1; eth0 → static 10.99.0.11/24, staged for the cluster LAN) + resolv.conf → Pi-hole/modem; on-node backups `*.bak-20261222`. `dietpi-config` may overwrite the hand-edited file. Key auth works for `dietpi` + `ansible`; factory-default `dietpi/dietpi` password still valid until changed.
- **B535-232 (no SIM) as cluster switch**: its factory LAN 192.168.8.0/24 overlaps the main /16 — must be re-subnetted to 10.99.0.0/24 before cabling; never leave it at defaults.
