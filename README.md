# automata

Declarative NixOS configurations for small autonomous development machines.

## Hosts

| Host | Hardware | Arch | User | Flake Output |
| --- | --- | --- | --- | --- |
| `heron` | Raspberry Pi 5 Model B Rev 1.0 (8 GB RAM) | `aarch64-linux` | `james` | `.#nixosConfigurations.heron` |

## Layout

- `flake.nix` — Flake entry point, custom CLI overlay, host configs, SD image output, checks.
- `hosts/<name>/` — Per-host hardware, filesystem, and upgrade settings.
- `modules/base.nix` — Core system, SSH, NetworkManager, Avahi mDNS, Wi-Fi bootstrap, Docker, `nix-ld`, user `james`, CLI utilities.
- `modules/dev-toolkit.nix` — Generic polyglot compilers, runtimes, build tools, graphics/audio libs, database/infra/media tooling, linters.
- `modules/ai-clis.nix` — Coding CLI tools and `ai-auth-status` headless login helper.
- `modules/auto-upgrade.nix` — Idle-aware scheduled flake self-upgrade (`automata-is-busy`, `automata-auto-upgrade`, systemd timer).
- `pkgs/` — Standalone derivations for CLIs packaged directly from upstream binaries (`agy`, `grok-cli`, `t3-cli`).
- `scripts/update-clis.sh` — Updates versions and SRI hashes in `pkgs/` from upstream releases (also run by the weekly update workflow).
- `tests/makefile.sh` — Tests for the remote operations `make` targets (part of `gmake check`).
- `tests/host.nix` — NixOS VM integration test (`packages.<system>.vm-test`).

## Building

On Linux with Nix installed, `make` invokes `nix` directly. On macOS, `gmake` runs inside a `linux/arm64` `nixos/nix` Docker container backed by a persistent `automata-nix` volume.

```bash
# Check formatting, lint, workflows, upgrade/auth scripts, and remote operations targets
gmake check

# Build the heron system toplevel
gmake build HOST=heron

# Build a flashable Raspberry Pi 5 SD image (writes build/heron.img.zst)
gmake image HOST=heron
```

### Building in CI

The `image` workflow builds the same image on an ARM runner. Trigger it by hand, then download the artifact once the run finishes:

```bash
gh workflow run image.yml -f host=heron
gh run list --workflow image.yml
gh run download <run-id> -n sd-image-heron -D build
```

Publishing a GitHub release also runs the workflow and attaches the image and checksum to that release. GitHub limits release assets to 2 GiB each, so the image is attached in parts; join them after downloading:

```bash
gh release download <tag> -p 'heron.img.zst*' -D build
cat build/heron.img.zst.part-* > build/heron.img.zst
```

Verify the checksum before flashing:

```bash
cd build
sha256sum --check heron.img.zst.sha256   # macOS: shasum -a 256 -c heron.img.zst.sha256
```

## Updating Custom CLIs

`scripts/update-clis.sh` needs `curl`, `jq`, and `openssl`, but not Nix:

```bash
# Report available updates without changing files
scripts/update-clis.sh --dry-run

# Update versions and hashes, then confirm the packages still build
scripts/update-clis.sh
gmake build/clis
```

## Flashing `heron`

1. Back up anything you want to keep from the existing SD card before overwriting it.
2. Flash `build/heron.img.zst` to the microSD card with Raspberry Pi Imager (Use custom) or `dd`:

   ```bash
   zstdcat build/heron.img.zst | sudo dd of=/dev/rdiskN bs=4m status=progress
   sync
   ```

3. *(Optional, headless Wi-Fi)* Before booting, mount the `FIRMWARE` FAT32 partition and write `wifi.nmconnection` with your network credentials:

   ```ini
   [connection]
   id=wifi
   type=wifi
   autoconnect=true

   [wifi]
   mode=infrastructure
   ssid=YOUR_NETWORK_SSID

   [wifi-security]
   key-mgmt=wpa-psk
   psk=YOUR_WIFI_PASSWORD

   [ipv4]
   method=auto

   [ipv6]
   method=auto
   ```

   On first boot, `wifi-bootstrap.service` copies the file to `/etc/NetworkManager/system-connections/wifi.nmconnection` with mode `0600` and removes the plaintext copy from `/boot/firmware`.

4. Boot the Pi and connect over mDNS:

   ```bash
   ssh james@heron.local
   ```

## Post-Boot Logins (Headless OAuth)

Run `ai-auth-status` to inspect credential state and print each login command:

```bash
claude auth login
grok login --device-auth
agy login --no-browser
t3 up --headless --connect
codex login --device-auth
gh auth login
```

User lingering is enabled for `james`, so background user services started via `t3 up --headless --connect` stay active across SSH disconnects.

## Idle-Aware Self-Upgrades

`heron` polls `https://github.com/jamesaorson/automata.git` (`main`) every 15 minutes (with up to 2 minutes of randomized jitter) and compares the remote commit to `/etc/automata-flake-rev`.

Before building **and again before switching**, `automata-is-busy` checks:

1. System inhibit file (`/var/lib/automata-upgrade/inhibit`) or user inhibit file (`~/.automata-upgrade-inhibit`).
2. Active `t3` threads via `t3 thread list --json` (an idle background `t3` server does not block upgrades).
3. Running coding CLI processes (`claude`, `codex`, `grok`, `agy`, `antigravity`).
4. Running compiler, build, VCS, Nix, or infrastructure processes.
5. Non-root PTYs under `/dev/pts/` active within the last 15 minutes.
6. 1-minute load average at or above `1.0`.

If a kernel or initrd update requires a reboot, it only reboots inside the configured local window (`03:00`–`05:00`) and only when `automata-is-busy` reports idle.

### Useful Commands

```bash
# Check whether the host is currently considered busy
automata-is-busy && echo busy || echo idle

# Pause auto-upgrades manually (system-wide or per-user)
sudo touch /var/lib/automata-upgrade/inhibit
touch ~/.automata-upgrade-inhibit

# Resume auto-upgrades
sudo rm -f /var/lib/automata-upgrade/inhibit
rm -f ~/.automata-upgrade-inhibit

# Inspect timer and recent upgrade logs
systemctl status automata-auto-upgrade.timer
journalctl -u automata-auto-upgrade.service -n 50

# Roll back to the previous NixOS generation
sudo nixos-rebuild switch --rollback
```

## Remote Operations

Manage a deployed host over SSH from a checkout of this repository:

```bash
# Build the local checkout and switch the host to it
gmake deploy

# Show the deployed revision, busy/idle state, upgrade timer, and recent upgrade logs
gmake status

# Switch back to the previous generation and print the resulting generation and revision
gmake rollback

# Address another host, or a host that is not reachable over mDNS
gmake status HOST=<name>
gmake deploy HOST=heron TARGET=james@192.0.2.10
```

| Variable | Default | Purpose |
| --- | --- | --- |
| `HOST` | `heron` | Flake configuration to deploy (`.#<HOST>`) |
| `TARGET` | `james@$(HOST).local` | SSH destination |

`status` and `rollback` only need `ssh`. `deploy` needs `nixos-rebuild` locally and the ability to build for the host's architecture; it does not run through the macOS Docker wrapper.

Auto-upgrades stay active after `deploy` and `rollback`: once idle, the host switches back to `main` if its revision differs. Create an inhibit file first (see [Useful Commands](#useful-commands)) to keep the deployed or rolled-back generation.

## Adding a Host

1. Create `hosts/<name>/default.nix` importing the appropriate hardware module plus `../../modules/{base,dev-toolkit,ai-clis,auto-upgrade}.nix`.
2. Set `networking.hostName`, `nixpkgs.hostPlatform`, `fileSystems`, `automata.autoUpgrade.flake = "github:jamesaorson/automata#<name>"`, and `system.stateVersion`.
3. Register `nixosConfigurations.<name>` (and optionally `sd-image-<name>`) in `flake.nix`.
4. Add `make build HOST=<name>` to `.github/workflows/check.yml`.
5. If the host has an `sd-image-<name>` output, add `<name>` to the `host` options in `.github/workflows/image.yml`.

## License

MIT-0 (see [LICENSE](LICENSE)).
