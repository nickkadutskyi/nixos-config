# System Configurations via Nix
My machines' configurations: nix-darwin on the Macs, NixOS on the Linux
machines, and Home Manager on all of them. It is specific to my setup, but
feel free to borrow from it.

This repository is public and builds on its own. A private repository,
[nixos-config-private](https://github.com/nickkadutskyi/nixos-config-private),
layers hosts, client details and network specifics on top of it (see
`extraLayers` under [Structure](#structure)), and is what the machines actually
switch to. Its `flake.lock` pins this repository; a workflow in it bumps that
pin, after evaluating every configuration, whenever this repository's `main`
changes.

# Set up a new machine

A new machine is set up in two stages: first this public configuration, which
installs 1Password and the tools, then, once 1Password is signed in, the
private configuration and the secrets. `<Hostname>` below is the machine's
name as used in the flakes, e.g. `mba2`.

## Before you start (on a machine that's already set up)

1. **1Password:** create a vault named exactly `<Hostname>` and, in it, an
   **SSH Key** item named `<Hostname>` (Ed25519). This key is for SSH login
   only; `sops-enroll` gives the machine its own age key for secrets.
2. **This repository:** add the machine:
   - `machines/<Hostname>.nix` (for NixOS also `machines/hardware/<Hostname>.nix`
     from `nixos-generate-config`)
   - a `darwinConfigurations.<Hostname>` or `nixosConfigurations.<Hostname>`
     entry in `flake.nix` with `roles = [ "personal" ];`, which loads the
     `personal.nix` and `<type>-personal.nix` files
   - its SSH public key (from the 1Password item) as `users/nick/ssh/<Hostname>.pub`.
     Add it to `lib/personal-keys.nix`, authorize it on GitHub, add the machine
     to `personalMachines` in `users/nick/personal.nix`, and switch the machines
     it will log in to.
3. **nixos-config-private:** add the same entry to its `flake.nix`, and any
   private files for the machine (see its README).
4. Push both. Shared personal secrets need nothing else: `sops-enroll` adds
   the new machine's key to them.

## macOS

1. Sign in to the Mac App Store for the Homebrew Bundle apps, then `xcode-select --install`.
2. On Apple Silicon, install upstream Nix with the official
   [NixOS Rust installer](https://github.com/NixOS/nix-installer). Run this
   as yourself; the installer asks for sudo. Open a new terminal afterwards
   and check that `nix --version` works and `diskutil info /nix` reports an
   encrypted volume.
   ```sh
   curl -sSfL https://channels.nixos.org/nix-latest/nix-installer | sh -s -- install macos --encrypt true --enable-flakes
   ```
3. Stage 1, straight from GitHub (no clone needed yet):
   ```sh
   bootstrap_nix_config=$(cat <<'EOF'
   extra-substituters = https://install.determinate.systems/ https://nix-community.cachix.org https://cache.numtide.com
   extra-trusted-public-keys = cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM= cache.flakehub.com-4:Asi8qIv291s0aYLyH6IOnr5Kf6+OF14WVjkE6t3xMio= nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs= niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=
   EOF
   )
   sudo env NIX_CONFIG="$bootstrap_nix_config" "$(command -v nix)" \
     run nix-darwin -- switch --flake 'github:nickkadutskyi/nixos-config#<Hostname>'
   ```
   Replace `<Hostname>` with the machine's flake name. `NIX_CONFIG` enables
   the public caches for the first switch so Nix and nightly Neovim can
   download instead of compile. Open a new terminal after switching and
   check `command -v nix` and `nix --version`: the system profile should now
   supply the `nix-src` fork. nix-darwin manages both the CLI and its regular
   `nix-daemon`. Neither `determinate-nixd` nor a FlakeHub login is needed.
   This installs the personal configuration with public caches only. No SOPS
   identity or private checkout is needed. The private switch enables the
   Xilo cache for subsequent builds. Publishing also needs the machine's own
   Xilo publisher token (see nixos-config-private's README).
4. Open **1Password**, sign in, and in Settings > Developer turn on **Use the
   SSH agent** and **Integrate with 1Password CLI**.
5. Stage 2: run `personal-setup` (as yourself, no sudo). It checks that
   1Password and GitHub over SSH work, clones both repositories with
   `jj git clone --colocate` into `~/Developer` (where `switch` looks for
   them), enrolls this machine's SOPS key and asks before running `switch`.
   Enrollment writes the private recipient changes for review and never
   publishes them. It never commits or pushes and is safe to run again. By hand:
   ```sh
   mkdir -p ~/Developer && cd ~/Developer
   jj git clone --colocate git@github.com:nickkadutskyi/nixos-config.git
   jj git clone --colocate git@github.com:nickkadutskyi/nixos-config-private.git
   cd nixos-config-private && sops-enroll
   switch
   ```
   Review and publish the private recipient changes afterwards so future
   updates and other machines keep this machine enrolled.

## NixOS

1. Install NixOS, enable flakes, and copy `/etc/nixos/hardware-configuration.nix`
   into this repository as `machines/hardware/<Hostname>.nix` (step 2 above).
2. Stage 1, after defining `bootstrap_nix_config` as in the macOS section:
   ```sh
   sudo env NIX_CONFIG="$bootstrap_nix_config" \
     nixos-rebuild switch --flake 'github:nickkadutskyi/nixos-config#<Hostname>'
   ```
3. Steps 4 and 5 as on macOS. On NixOS the checkouts can also live in
   `~/.config` instead of `~/Developer`.

## Installing over SSH

`sops-enroll --ssh <alias> <Hostname>` enrolls a machine from the machine you
run it on, where 1Password approves. Add `--server` for a server, which gets
only its own files.

## x2400 (server)

x2400 decrypts its secrets with its own key in `/var/lib/sops-nix/key.txt`.
Its SSH host key and its initrd's host key stay in its 1Password vault
(`x2400-host`, `x2400-initrd-host`). A reinstall puts both back, so pinned
host keys and Rex hosts keep working. The [Makefile](Makefile) drives it from
a personal machine with
nixos-config-private next to this checkout. It needs GNU Make 3.82 or later,
which Home Manager installs on the Macs ahead of macOS's 3.81; before a Mac's
first switch, run it as `nix run nixpkgs#gnumake -- <target>`.

- `make x2400/deploy` (or `make deploy`): build x2400 on mba1, push to Xilo,
  switch. `BUILDER=x2400` builds on x2400 itself when mba1 is away. `make
  deploy HOST=<ssh alias> NAME=<nixosConfiguration>` deploys another NixOS host
  the same way. It stops when the host's hostname isn't `NAME`; `FORCE=1`
  deploys anyway.
- Reinstall: boot the NixOS installer, set a root password with `passwd`, then
  `make x2400/install NIXADDR=<installer IP>` (erases the disk, installs a base
  system with the host keys), unlock the disk at the console, and
  `make x2400/bootstrap NIXADDR=<x2400 IP>`.

## kb-rog0-wsl (NixOS in WSL)

NixOS in WSL on kb-rog0, a Windows laptop with another admin. A Windows admin
can read everything in WSL, so it gets no secrets and isn't enrolled with
`sops-enroll`. SSH listens on port 2222, at the laptop's own addresses.

- `make kb-rog0-wsl/deploy`: build it on itself and switch it. `BUILDER=mba1`
  builds on mba1 and copies the result over SSH.
- NixOS also writes two things to nick's home folder on Windows, at every start
  and switch: `.wslconfig`, which applies after a `wsl --shutdown`, and the
  setup of the llama.cpp server that runs there. When that setup has to run, the
  deploy says so. In PowerShell as administrator, or with `ssh kb-rog0`:
  ```powershell
  powershell -ExecutionPolicy Bypass -File C:\Users\nick\llama-cpp\setup.ps1
  ```
- Reinstall, as nick in an admin PowerShell on kb-rog0:
  1. Install the `.msi` from the
     [WSL releases](https://github.com/microsoft/WSL/releases/latest). Over SSH,
     `wsl --install` exits without installing anything.
  2. Create `%USERPROFILE%\.wslconfig`. NixOS keeps it up to date later, but
     WSL needs it from the first start:
     ```ini
     [general]
     instanceIdleTimeout=-1

     [wsl2]
     networkingMode=mirrored
     memory=32GB
     vmIdleTimeout=-1
     ```
  3. Download `nixos.wsl` from the
     [NixOS-WSL releases](https://github.com/nix-community/NixOS-WSL/releases/latest)
     and install it:
     ```powershell
     wsl --install --from-file nixos.wsl --name kb-rog0-wsl --no-launch
     ```
  4. In `wsl -d kb-rog0-wsl -u root`, after defining `bootstrap_nix_config` as
     in the macOS section, build the system. Use `boot`, not `switch`, because
     the default user changes to nick:
     ```sh
     NIX_CONFIG="experimental-features = nix-command flakes
     $bootstrap_nix_config" \
       nixos-rebuild boot --flake 'github:nickkadutskyi/nixos-config#kb-rog0-wsl'
     ```
     Then activate it from PowerShell:
     ```powershell
     wsl -t kb-rog0-wsl; wsl -d kb-rog0-wsl --user root exit; wsl -t kb-rog0-wsl
     ```
  5. Let SSH in from the LAN and the tailnet, and start NixOS at boot without
     a login:
     ```powershell
     New-NetFirewallHyperVRule -Name kb-rog0-wsl-ssh -DisplayName 'NixOS in WSL: SSH on 2222' `
       -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol TCP `
       -LocalPorts 2222 -RemoteAddresses LocalSubnet,100.64.0.0/10,fd7a:115c:a1e0::/48 -Action Allow
     Register-ScheduledTask kb-rog0-wsl -Trigger (New-ScheduledTaskTrigger -AtStartup) `
       -Action (New-ScheduledTaskAction 'C:\Program Files\WSL\wsl.exe' `
         '-d kb-rog0-wsl -u root --exec /bin/sh -c "exec sleep infinity"') `
       -Principal (New-ScheduledTaskPrincipal kb-rog0\nick -LogonType S4U -RunLevel Limited) `
       -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
         -StartWhenAvailable -ExecutionTimeLimit 0 -RestartCount 10 -RestartInterval 0:1)
     ```
  6. Pin its new SSH host key in nixos-config-private's `known_hosts`, `switch`
     a Mac, and run `make kb-rog0-wsl/deploy` there to add Rex.

## Local models

Two llama.cpp servers, for the tailnet only. Each has a chat page at its address
and an OpenAI-compatible API under `/v1`. Without requests, Qwen4 leaves memory
after a day and Muse Glimmer after 8 hours. The next request loads it again.

- `http://kb-rog0:8080`: Qwen4, on Windows. Set in
  `systems/nixos-kb-rog0-wsl.nix`.
- `http://mini0:8080`: Muse Glimmer 1.5, set in `systems/darwin-mini0.nix`. The
  first start downloads 18 GB. `/var/lib/llama-cpp` has the models, also those no
  longer used, and `server.log`. To restart it:
  ```sh
  sudo launchctl kickstart -k system/org.nixos.llama-cpp
  ```

## Day to day

- `switch` on any machine, locally or over SSH: it fetches both repositories,
  builds with the local `nixos-config` checkout when that is ahead of the
  private lock, and asks for sudo only to activate. `switch --dry-run` shows
  what it would do.
- Push this repository's `main`: the private lock follows within minutes.

## Secrets

[sops-nix](https://github.com/Mic92/sops-nix) with a post-quantum age key per
machine, in root-only `/var/lib/sops-nix/key.txt`. Nothing under `~/.config/sops`
decrypts a file.

| Key | Where | Decrypts |
|---|---|---|
| machine | `/var/lib/sops-nix/key.txt`, enrolled with `sops-enroll` | `secrets/personal/` and `secrets/<Hostname>/` on a personal machine; `secrets/<Hostname>/` only on a server |
| admin | `op://Admin/sops-admin` in 1Password, never on disk | every file |

All encrypted files, secret declarations and `.sops.yaml` live in the private
repository. Run SOPS from its root as `sops-edit`, which adds the admin key
from 1Password. Recipients are listed in the private `secrets/recipients/`:
after changing them, run `sops-enroll --sync`, which rewrites `.sops.yaml` and
shows whose access changes, then `sops-edit updatekeys -y <file>` for each
file it lists. `sops-enroll --check` verifies the policy and every file.

# Structure

Configurations are split into machine, system, and user configuration. `mkSystem`
loads this repository plus any roots passed through `extraLayers`, such as a
private repository:

```nix
nixos-config.mkSystem "mba0" {
  system = "aarch64-darwin";
  user = "nick";
  isDarwin = true;
  roles = [ "personal" ];
  extraLayers = [ ./. ];
  extraSpecialArgs.privateInputs = inputs;
}
```

Each root may contain `machines/`, `systems/`, and `users/<user>/`. Entry files
are selected independently in each root and composed in the same module
evaluation. A private entry does not replace or need to import the public entry.

**Machines** represent physical or virtual devices and located in `/machines`.
They hold only what belongs to one device:

- `<machine>.nix`, named after the device's hostname: its identity, boot
  loader, disks, device-specific services and its `system.stateVersion`
- for NixOS, the hardware scan in `/machines/hardware/<machine>.nix`, imported
  by the machine file

For each root, `mkSystem` loads `machines/<machine>.nix` if it exists, and
nothing else from `machines/`. At least one root must provide this file.
Hardware files are loaded only through explicit `imports`. Policy shared by
several machines goes in `systems/`.

**Systems** represent OS-level or architecture-level configurations located in `/systems`.
These configurations can have:

- shared configs for all systems named `shared.nix` by default
- shared configs by system type named `[darwin|nixos].nix`
- role configs named `[role].nix` or `[darwin|nixos]-[role].nix`, e.g.
  `server.nix` or `darwin-personal.nix` (see Roles)
- By architecture and OS named `[system]-[hostname].nix`, e.g. `aarch64-darwin-mba0.nix`
- By system type named `[darwin|nixos]-[hostname].nix`

**Users** represent user-level configurations located in `/users`.
Each user's directory, `/users/<user>/`, follows the same entry-file selection
rules as `systems/` and supplies Home Manager configuration for that user.

## Entry-file selection

Within each root, `mkSystem` loads these files from each of `systems/` and
`users/<user>/`, each only if it exists:

- Baselines, on every host:
  - `shared.nix`
  - `<systemType>.nix`, where `systemType` is `darwin` when `isDarwin = true`, otherwise `nixos`
- The host file, the first that exists of:
  1. `<system>-<machine>.nix`, e.g. `aarch64-darwin-mba0.nix`
  2. `<systemType>-<machine>.nix`, e.g. `darwin-mba0.nix`

A host file doesn't need to import the baselines, and a host can't skip them:
override a single setting with `lib.mkForce` instead. Importing a baseline
anyway is harmless, since the module system loads each file once. Put settings
only some machines need in a role file, such as `nixos-personal.nix`.

Every root is loaded the same way, and the public root's files still
participate when a private root has its own.

## Roles

`roles` lists what kind of machine a host is, such as `[ "personal" ]` or
`[ "server" ]`. For each role, `mkSystem` loads `<role>.nix` and
`<systemType>-<role>.nix` from `systems/` and `users/<user>/` of every root,
each only if it exists. A role with no file anywhere fails evaluation, so a
misspelled role doesn't silently load nothing. Host files may still import
role files; each file loads once.

## Merging layers

Which files load does not assign option priorities.
Later roots do not automatically override earlier ones, and root order does not
guarantee public-first concatenation of lists or text. All selected modules use
the standard Nix module merge rules:

- Use `lib.mkDefault` for preferences that ordinary definitions may override.
- Use `lib.mkForce` to deliberately override ordinary definitions of an option.
- Use `lib.mkBefore` or `lib.mkAfter` when the order of merged lists or text matters.
- Use `lib.mkMerge` to combine definitions, without giving later definitions precedence.

Conflicting scalar definitions at the same priority can produce an evaluation
error; being in a private or more specific entry file does not resolve that conflict.
