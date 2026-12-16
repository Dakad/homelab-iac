# HomeLab IAC with Ansible

Little repo to host ansible config about my homelab's rapberry-pi clusters and laptop

## Setup & Usage

This project uses `mise` to manage the environment and `bin/setup` for initial configuration.

### Initial Setup

Run the setup script to install required tools and configure the local environment:

```bash
./bin/setup
```

### Running Playbooks

Use `mise` to run the defined tasks (e.g., bootstrap, maintenance, etc.):

```bash
# Examples:
mise run ansible:bootstrap            # create user + sudo + key on the homelab Pi(s)
mise run ansible:bootstrap:local      # generate/keep THIS device's SSH key, install on the host
mise run ansible:full                 # run all homelab plays (bootstrap + update)
mise run ansible:shell rasphermes "uptime"
```

### Local SSH key (dev-tooling hygiene)

Every device gets its own SSH key. `mise run ansible:bootstrap:local` generates/keeps `~/.ssh/ansible.id_ed25519` and installs the key onto the homelab host. There is no committed public key — the key is pushed to the host directly from this device's local `~/.ssh/`.


## Hermes Agent

Deploys the Hermes Agent (Podman container + systemd unit) to `rasphermes`:

```bash
mise run ansible:hermes
```

Requires the API server key in a local (git-ignored) vault file, same pattern as the DuckDNS token:

```yaml
# group_vars/all/hermes.yml.vault
_api_server_key_src: "<your key>"
```

Create it with `ansible-vault encrypt group_vars/all/hermes.yml.vault` (password comes from the macOS keychain via `bin/vault-pass.sh`).

The play also opens an SSH tunnel from this machine (http://localhost:8000 -> the Pi's dashboard). To deploy without opening the tunnel, limit to the Pi:

```bash
ansible-playbook --limit rasphermes playbooks/hermes.yml
```

### Verification
To verify the status of the container and the systemd service, use the following commands:

1.  **Check Systemd Service Status:**
    ```bash
    systemctl status container-hermes-agent.service
    ```
2.  **Check Podman Container Status:**
    ```bash
    podman ps -f name=hermes-agent
    ```
3.  **Check Container Logs:**
    ```bash
    podman logs -f hermes-agent
    ```

