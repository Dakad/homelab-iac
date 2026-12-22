# k3s RPi cluster — facts & Ethernet plan (verified 2026-12-22)

Goal: 4× Pi 4 as a k3s cluster (1 control + 3 workers). Cluster traffic (etcd quorum, flannel VXLAN, kubelet, pod-to-pod) rides **Ethernet** through a recycled Huawei B535-232 (4G LTE router, no SIM) used as a switch; **Wi-Fi stays for internet**. Discovery evidence for the LAN itself lives in `docs/network-map.md`.

## Verified facts (2026-12-22, probed over SSH)

- Main LAN is a flat **192.168.0.0/16**, gateway/modem = **192.168.1.1** (mymodem), Pi-hole DNS = rasphermes 192.168.1.100.
- Control node: `rpi-control-10` = 192.168.0.210 (wlan0), Pi 4 B Rev 1.4, DietPi (Debian 12 bookworm), k3s **v1.30.5+k3s1 active ~590d**. MACs: eth0 `e4:5f:01:c4:b8:cd`, wlan0 `e4:5f:01:c4:b8:ce`. eth0 present, admin-DOWN.
- The control node's `/etc/network/interfaces` was **stale from before the network relayout** (dead gateway 192.168.0.1 → no internet, malformed eth0 stanza). **FIXED 2026-12-22 (phase 1)**: file rewritten — wlan0 gateway → 192.168.1.1, eth0 → static 10.99.0.11/24 no-gateway (allow-hotplug), resolv.conf → Pi-hole + modem. Internet + DNS verified from the node. On-node backups: `/etc/network/interfaces.bak-20261222`, `/etc/resolv.conf.bak-20261222`. `dietpi-config` may overwrite the hand-edited file — re-check after using it.
- SSH: factory-default `dietpi/dietpi` still works on the control node; **key auth now works for `dietpi` and `ansible`** (bootstrap_hosts.yml run 2026-12-22). Workers still need bootstrap when they come up.
- Stale k3s registrations to delete before workers rejoin: `rpi-worker-11` (192.168.0.211), `rpi-worker-12` (192.168.0.212) — both NotReady, 590d old, with leftover flannel routes 10.42.1.0/24 and 10.42.3.0/24.

## B535-232 as the cluster switch

- No SIM → WAN dead, but LAN switch + DHCP + web UI work. Effectively an isolated 4-port Gigabit switch with its own subnet. 4 LAN ports = exactly 4 Pis, **no spare**.
- **Factory LAN subnet is 192.168.8.0/24 (gateway 192.168.8.1) — that sits INSIDE the main 192.168.0.0/16.** Overlapping address space across two interfaces per node is a routing-ambiguity trap. → Change the B535 LAN subnet in its web UI **before cabling**.
- Planned subnet: **10.99.0.0/24** (B535 gateway 10.99.0.1). Avoids 192.168.0.0/16 (main LAN), 10.42.0.0/16 (flannel pod CIDR, already in use), 172.17.0.0/16 (docker0).
- Leave the B535's own Wi-Fi off to avoid a second competing SSID.

## Per-node network plan

- eth0: static **10.99.0.11** (control), **.12/.13/.14** (workers), /24, **no gateway** → pure cluster LAN. Rewrite the malformed eth0 stanza in `/etc/network/interfaces`.
- wlan0: main network (keep existing addresses), default route stays here → internet.
- Result: etcd/flannel/kubelet traffic egresses eth0 (connected route, more specific), internet egresses wlan0.

## k3s design decision — PROPOSED, pending confirmation

- Set k3s `node-ip` (service args) to each node's **eth0 address** so the API server, etcd peer URLs, kubelet registration and flannel VXLAN all use 10.99.0.x → all cluster traffic rides Ethernet at Gigabit instead of over Wi-Fi.
- Trade-off: node IPs become unreachable **from** the main LAN (the B535 subnet is isolated). External access to the API/services would go through the wlan0 IPs instead. This matches the stated rule: local cluster = Ethernet, anything outside = Wi-Fi.
- Alternative (keep node-ip on wlan0) makes the Ethernet plan pointless for k3s.

## Where this lands in IaC

- group_vars for the `[rpi_kube]` groups (branch `feature/add-k3s-rpi-cluster-playbook`): cluster subnet, per-node eth0 IPs, k3s `node-ip`/`node-external-ip` flags.
- Bootstrap playbook per node (key auth + `ansible` user) before cluster plays.
- Workers aren't up yet; when they boot, expect factory-default creds + the same stale config pattern if they were imaged from the same source.