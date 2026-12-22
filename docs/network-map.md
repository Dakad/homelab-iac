# Network map — discovered 2026-11-06

Passive discovery only (Pi-hole DHCP leases + FTL `network` table, local ARP cache, OUI lookup). No logins.
LAN is 192.168.0.0/16 (Mac en0 = 192.168.91.55/16). DNS = Pi-hole on rasphermes.home:53. Gateway = mymodem 192.168.1.1.

| IP | Name (PTR/DHCP) | MAC | Vendor/OUI | Device |
|---|---|---|---|---|
| 192.168.1.1 | mymodem | f0:4d:d4:58:b6:8b | — | gateway/router |
| 192.168.1.28 | truneas.home | 60:cf:84:d9:1c:5f | ASUSTek | TrueNAS (alt IP 192.168.1.18, 192.168.14.226) |
| 192.168.1.100 | rasphermes.home | e4:5f:01:c4:b8:52 | **Raspberry Pi Trading** | **RPi — DietPi + Pi-hole :53 (LAN DNS)** |
| **192.168.0.210** | **rpi-control-10.local** (mDNS only; no `.home` PTR) | e4:5f:01:c4:b8:ce | **Raspberry Pi Trading** | **RPi — the masternode/cluster box, formerly alias raspshiva)** |
| 192.168.87.85 | asus-rog-flow14.home | 60:dd:8e:c7:bb:b8 | Intel | ASUS ROG Flow 14 laptop |
| 192.168.58.220 | asusu-manjaro-22.home | ce:28:bc:ac:6b:84 | Intel | Manjaro laptop (alt IP 192.168.1.50) |
| 192.168.91.55 | MacBookPro.home | c2:f9:27:7f:65:9f | Apple | this Mac (alt IP 192.168.32.185) |

## Findings
- Exactly **two** Raspberry Pi OUI (E4:5F:01) devices on the LAN: `rasphermes` (192.168.1.100) and **192.168.0.210**.
- 192.168.0.210's current hostname (via mDNS reverse-PTR) is **`rpi-control-10.local`** — it is NOT in Pi-hole `.home` DNS (`rpi-control-10.home` and `raspshiva.home` both NXDOMAIN). Formerly aliased `raspshiva`.
- To make it resolvable as `.home`, we need to add a Pi-hole Local DNS record `rpi-control-10.home -> 192.168.0.210`.
- `~/.ssh/rpi_id_ed25519` was created recently and is **not authorized on any Pi yet** → Ansible/SSH logins will fail until the key is pushed (bootstrap step). Do not attempt logins before that.
- `osmc-Prentis` is a Vero V (per owner), not a Raspberry Pi.

## Update 2026-12-22 — verified against rpi-control-10 itself (SSH login worked)

- Main LAN confirmed as a flat **192.168.0.0/16**; modem/gateway = **192.168.1.1** (mymodem). Pi-hole DNS = rasphermes 192.168.1.100.
- **rpi-control-10 had NO internet** (stale pre-relayout static config: dead gateway 192.168.0.1, dead resolv.conf nameservers, malformed eth0 stanza). **FIXED 2026-12-22 (phase 1)**: `/etc/network/interfaces` rewritten (wlan0 gateway → 192.168.1.1; eth0 → proper static 10.99.0.11/24, no gateway, allow-hotplug — staged for the cluster LAN), resolv.conf → 192.168.1.100 (Pi-hole) + 192.168.1.1 (modem). Verified from the node: INTERNET-OK + DNS-OK. Backups on the node: `/etc/network/interfaces.bak-20261222`, `/etc/resolv.conf.bak-20261222`. Caveats: `dietpi-config` may overwrite the hand-edited interfaces file; reboot-persistence untested (590d-uptime node, not rebooting just to verify).
- SSH to 192.168.0.210: factory-default `dietpi/dietpi` still works (change it at some point). **Key auth now works for `dietpi` AND `ansible`** — bootstrap_hosts.yml run 2026-12-22 (ansible user created, NOPASSWD sudo, controller key installed; verified via `ansible rpi-control-10 -u ansible`). Note: the master's authorized_keys also carries an older unrelated "Homelab Ansible" key (SHA256:I3nE4pyY…) — audit when convenient. (Supersedes the 2026-11-06 "do not attempt logins" note.)
- k3s state on the master: **v1.30.5+k3s1, active ~590d**, control-plane Ready. Stale NotReady registrations: `rpi-worker-11` (192.168.0.211), `rpi-worker-12` (192.168.0.212); stale flannel pod-CIDR routes 10.42.1.0/24 and 10.42.3.0/24 still in the table. Delete the stale Node objects before workers rejoin.
- Master hardware/MACs: Pi 4 Model B Rev 1.4, DietPi (Debian 12 bookworm), kernel 6.1.21-v8+. eth0 = `e4:5f:01:c4:b8:cd`, wlan0 = `e4:5f:01:c4:b8:ce`. Docker present but idle (docker0 NO-CARRIER, 172.17.0.0/16).
- Cluster Ethernet plan (B535-232 subnet change, static eth0 IPs, k3s `node-ip` decision): see `docs/k3s-cluster.md`.
