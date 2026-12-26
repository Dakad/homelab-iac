# Edge proxy & DuckDNS — what & why

rasphermes is the entrypoint + exitpoint for the homelab. This doc explains **why** each piece exists and **how the moving parts fit**, so it's readable standalone.

## The network role of rasphermes

```
Internet
   │ :80 / :443
   ▼
┌──────────────────────────────────────────────┐
│       rasphermes.home (192.168.1.100)        │
│  ┌────────────┐  :80/:443  ┌──────────────┐  │
│  │  Corvus    │──────────▶│  services     │  │
│  │  (edge WAF │  forward  │  on other     │  │
│  │  proxy)    │  by IP    │  VLANs        │  │
│  └────────────┘           └───────────────┘  │
│  ┌────────────┐  :53                         │
│  │  Pi-hole   │◀─── LAN DNS ─────────────┐   │
│  └────────────┘                          │   │
└──────────────────────────────────────────────┘
     :22  ansible bootstrap                ▼
                                          │ 192.168.x (VLANs via OpenWRT)
                                         TrueNAS / AI box / phones / TV
```

- **Inbound:** visitors hit `:80`/`:443` on rasphermes → Corvus forwards to a service by its **private IP** (e.g. `10.2.0.x`). Corvus doesn't need to run next to the service; it just needs to reach it over the LAN.
- **LAN DNS:** Pi-hole on `rasphermes:53` answers internal names. The OpenWRT router (future) points DHCP clients there.
- **DuckDNS:** the A record keeps the home IP fresh. Corvus is **not** involved yet (plain HTTP). See the DuckDNS section below.

## Corvus (edge proxy)

**Why a reverse proxy instead of exposing services directly?**

- One place on `:80`/`:443` that every service flows through.
- Built-in WAF (attack blocking, IP lists, bans) — free, like Nginx Proxy Manager.
- TLS in one place if you later add certs.

**Image:** `ghcr.io/corvus-gateway/gateway:1.12.2` — pinned to the latest **stable** release. Note the GHCR package is named `gateway`, not `corvus` (the GitHub *repo* is `corvus-gateway/corvus`, but it publishes as `ghcr.io/corvus-gateway/gateway`). `ghcr.io` = GitHub Container Registry. We do **not** use `:latest`: a pin means a bad upgrade can't silently break your proxy, and you can see exactly what Ansible deploys. (There are `-rc.1` release candidates, but RCs are untested — pin the stable line for now.)

**Why Ansible manages the data dir, not the image?**
Docker images move (tag `latest` changes). If Ansible tried to `podman pull` and diff the image, every run would "change" it. The right split:

- **Ansible** owns the _declarative_ config: the host data dir + ownership + the container's ports/env/user.
- **Podman** owns the _runtime_: pull the image, apply the container config, upgrade.

That's why the playbook (`playbooks/02-corvus.yml`) uses the `containers.podman` modules:

1. installs `podman` and the `containers.podman` collection if not present,
2. ensures the host data dir `/var/lib/corvus` exists, owned by the container's user (`10001`),
3. pulls the pinned image `ghcr.io/corvus-gateway/gateway:1.12.2` (host auto-detects the Pi's arch),
4. creates the `corvus` pod (publishes `18080/443/9443`) and the `app-web` container
   (uid/gid `10001`, bind mount `/var/lib/corvus:/data`, env),
5. generates systemd units with `restart_policy: always` and starts the service,
6. waits until `:18080` answers,
7. installs the nightly whole-dir backup (`/usr/local/bin/corvus_backup.sh` +
   `/etc/cron.d/corvus-backup`, 03:15 daily): tars everything under
   `/var/lib/corvus` into `/var/backups/corvus`, keeping the newest 14.
   Local-only by design — protects against volume deletion/corruption, not
   against SD-card death (the original lives on the same card).

No `docker compose` file is copied or re-applied — an upgrade just happens when you
re-run the play and the image version changes.

**`user: "10001:10001"`** — the Corvus image runs as unprivileged uid/gid `10001` and owns its data dir. We must create that dir with the same owner before binding it in, otherwise the container can't write its db/secrets.

**Data lives on the host, not in a named volume.** The whole Corvus data dir
(`corvus.db`, `secrets/`, `certs/`, `nginx/`, `history/`, `geoip/`) is the
plain host directory `/var/lib/corvus`, bind-mounted at `/data`. It replaced
the old podman named volume `app_data` (the playbook migrates the old volume's
contents one-time, then leaves the volume in place for you to verify and drop:
`podman volume rm app_data`). Being a host dir means `ls`/`tar`/`rsync` see it
directly — that's what the nightly backup tars.

## DuckDNS (dynamic DNS)

The home ISP reassigns the public IP. DuckDNS gives you a free domain (`yourname.duckdns.org`) and updates its A record whenever the IP changes.

**Two API calls:**

- `GET  https://duckdns.org/api/getToken` → returns your `token`
- `POST https://duckdns.org/api/query?subdomain=<sub>&token=<token>` → updates the record (IP auto-detected from the internet)

**Who writes the record?** Only one process can be the writer per subdomain. We chose **rasphermes** as the updater: an hourly cron runs the script, which curls DuckDNS only when the IP actually changed. The token lives on rasphermes in a local env file, never in this repo.

## HTTPS via DuckDNS DNS-01 (playbooks/02b-corvus-https.yml)

Corvus gets Let's Encrypt certificates for the `*.duckdns.org` family through
its **built-in DuckDNS DNS-01 provider** (`dns_duckdns_token`, the same account
token the hourly A-record updater uses). DNS-01 needs **no inbound port**:
Corvus writes the `_acme-challenge` TXT record through the DuckDNS API, Let's
Encrypt validates it at the public name servers, and the cert lands in the data
dir. That makes it the right challenge here — it works while the router
forwards nothing (LAN-only phase) and for names not yet reachable from the
internet. The A-record updater never sends `clear=true`, and the TXT and A
parameters are independent, so updater and cert issuance never fight.

DuckDNS quirk (from its API spec): a TXT record set on a name applies to that
name **and all its sub-subdomains** — so registering the family once covers
every per-service subdomain (`hermes.rasphermes.duckdns.org` etc.) added later.
DuckDNS has no wildcards; each registered name gets its own certificate.

**One-time prerequisite — an API token** (tokens can only be created in the
console, never by a token):

1. Sign in: `https://rasphermes.home:9443`
2. Settings → **API tokens** → create one (role: **operator** suffices)
3. `ansible-vault edit group_vars/all/corvus.yml.vault` → set
   `CORVUS_API_TOKEN: cvs_...` (the file is gitignored like the DuckDNS one)

Then `mise run play:corvus-https`: it verifies the token, saves the DuckDNS DNS
credential (create-if-absent; the stored secret is never readable again — to
rotate, use the console's *Replace secret* or delete and re-run), orders the
certificate for `corvus_https_domains` (DNS-01; contact email is a GitHub
noreply address — LE rejects contact domains that aren't a public suffix, so
LAN-only addresses like `@rasphermes.home` fail account registration with
`invalidContact`), and polls until Let's Encrypt has validated.
Adding a per-service subdomain later = append it to `corvus_https_domains` and
re-run.

External visitors additionally need the router to forward TCP 443 → rasphermes
(the DuckDNS A record already points at the public IP). Until then, access is
LAN-only.

## How to add a proxy host (the actual work)

Corvus configures itself in the console (`:9443`). To forward a domain:

1. Console → **Proxy hosts → Add proxy host**
   - **Domains:** `service.duckdns.org` (or `rasphermes.duckdns.org`)
   - **Scheme:** `http`
   - **Host / IP:** `10.2.0.x` (the service's private IP)
   - **Port:** `80`
2. Save → Corvus creates a new config version, tests `openresty -t`, deploys without dropping connections.

**Watch the forward host name:** Corvus resolves names via public DNS at request time and does **not** append search domains. Use the **full name** (`service.duckdns.org`), not a short one (`service`), or you get 502.

## Playbook order (dependency)

Corvus depends on the DuckDNS play. Ansible has no native "play B is a prerequisite of play A" between separate files, so 02-corvus.yml runs the duckdns playbook as an ordered task (task #0). Running corvus automatically runs duckdns first, then the guard task (task #1) verifies the token file exists.

```bash
# Just run corvus — it runs duckdns first, then checks the prerequisite
ansible rasphermes -i ./hosts.ini -t corvus --user dietpi --private-key=...

# Or run them in order manually
ansible-playbook playbooks/01-duckdns.yml playbooks/02-corvus.yml
```

- Task #0: runs the duckdns play **only if** `/etc/duckdns/duckdns.env` is
  absent (skipped when already set up).
- Task #1: guard — fails loudly if the token env file is missing.

## Public access, IPv6 and router

**IPv6 is the current public path**

Proximus provides a public IPv6 prefix. The Pi has a stable global IPv6 address, e.g. `2a02:a03f:64a1:4a00:e65f:1ff:fec4:b852`. IPv6 is end-to-end, no NAT, so inbound from the internet works without any port-forward.

The DuckDNS updater was extended to publish an AAAA record for `rasphermes.duckdns.org`. `scripts/duckdns_update.sh` now detects the public IPv6 via `curl -6` and pushes it with the `ipv6=` parameter. DuckDNS accepts manual IPv6 updates even though it cannot auto-detect IPv6. Once the AAAA is live, `*.rasphermes.duckdns.org` resolves over IPv6 and Corvus proxy hosts are reachable from mobile/cellular without any router changes.

Local access caveat: browsers on the LAN resolve both A and AAAA. The A record points to `109.128.133.119`, which is behind a double NAT:
```
Internet → Proximus modem 10.24.1.38 → TP-Link 192.168.1.1 → Pi 192.168.1.100
```
IPv4 hairpin does not work, so local clients time out on the A record. The fix is split-horizon DNS: make Pi-hole resolve `*.rasphermes.duckdns.org` to `192.168.1.100` for LAN clients. Public access continues over IPv6.

**Router / Proximus notes**

* TP-Link at 192.168.1.1 is the LAN router. The IPv4 portmap that was created:
  * Service: None
  * Protocol: TCP-UDP
  * External Port Start/End: 443
  * Internal Port: 443
  * Internal Host: 192.168.1.100
  * Remote host: Any
  * Status: OK
* DMZ was enabled on the TP-Link pointing at rasphermes `e4:5f:01:c4:b8:52`. DMZ only affects traffic that reaches the TP-Link; it does not bypass the Proximus modem.
* The Proximus modem is upstream at 10.24.1.38. Inbound IPv4 never reaches the TP-Link because the modem has no port-forward/DMZ to the TP-Link’s WAN IP on `10.24.1.0/24`. That is why IPv4 public access is not possible without a change on the Proximus box or bridge mode.
* Firewall level on TP-Link is Medium. Medium permits traffic authorized by port-forwarding/DMZ. Lowering to Low was tested and did not help, confirming the block is upstream.

If IPv4 public access is required later, options are:
* Ask Proximus for a public IPv4 / bridge mode, then port-forward 443 on the Proximus modem to the TP-Link WAN IP.
* Keep IPv6 as the public path and use split-horizon DNS for local names.

## Re-running / upgrading

```bash
# on rasphermes, as dietpi (passwordless sudo) or root:
ansible rasphermes -i ./hosts.ini -t corvus --user dietpi --private-key=...
```

- Changing the container config and re-running → the `podman_container` module re-applies it.
- New Corvus version → re-run the play; the `podman_image` module pulls the new pinned tag and `systemd` restarts the service.
