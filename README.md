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
name as used in the flakes, e.g. `Nicks-MacBook-Air-2`.

## Before you start (on a machine that's already set up)

1. **1Password:** create a vault named exactly `<Hostname>` and, in it, an
   **SSH Key** item named `<Hostname>` (Ed25519). The vault `Personal-Machine`
   (SSH key `Personal-Machine`) must exist too; every personal machine shares
   it. `init-age.sh` derives the machine's age keys from these two keys.
2. **This repository:** add the machine:
   - `machines/<Hostname>.nix` (for NixOS also `machines/hardware/<Hostname>.nix`
     from `nixos-generate-config`), importing `personal.nix`/`darwin-personal.nix`
     or `nixos-personal.nix` like the other personal machines
   - a `darwinConfigurations.<Hostname>` or `nixosConfigurations.<Hostname>`
     entry in `flake.nix`
   - its SSH public key (from the 1Password item) as `users/nick/ssh/<Hostname>.pub`
3. **nixos-config-private:** add the same entry to its `flake.nix`, and any
   private files for the machine (see its README).
4. Push both. Secrets shared by personal machines need nothing else: they are
   encrypted for the `Personal-Machine` key.

## macOS

1. `xcode-select --install`
2. Install Nix, e.g. with the
   [Determinate Nix Installer](https://github.com/DeterminateSystems/nix-installer).
3. Stage 1, straight from GitHub (no clone needed yet):
   ```sh
   sudo nix run nix-darwin -- switch --flake github:nickkadutskyi/nixos-config#<Hostname>
   ```
   Setting up secrets fails at the end of this first run, because there are no
   age keys yet. That's expected.
4. Open **1Password**, sign in, and in Settings > Developer turn on **Use the
   SSH agent** and **Integrate with 1Password CLI**.
5. Clone both repositories into `~/Developer` (where `switch` looks for them):
   ```sh
   mkdir -p ~/Developer && cd ~/Developer
   jj git clone --colocate git@github.com:nickkadutskyi/nixos-config.git
   jj git clone --colocate git@github.com:nickkadutskyi/nixos-config-private.git
   ```
6. Install the age keys (personal and machine) from 1Password:
   ```sh
   ~/Developer/nixos-config/init-age.sh
   ```
   If the vault `<Hostname>` or its SSH key is missing, it says what to create,
   installs the personal key anyway, and you run it again afterwards.
7. Stage 2: `switch` (no sudo; it asks for it only to activate).

## NixOS

1. Install NixOS, enable flakes, and copy `/etc/nixos/hardware-configuration.nix`
   into this repository as `machines/hardware/<Hostname>.nix` (step 2 above).
2. Stage 1:
   ```sh
   sudo nixos-rebuild switch --flake github:nickkadutskyi/nixos-config#<Hostname>
   ```
3. Steps 4 to 7 as on macOS. On NixOS the checkouts can also live in
   `~/.config` instead of `~/Developer`.

## A machine without 1Password (e.g. a server)

From a personal machine, install only its machine key over SSH:
```sh
./init-age.sh --ssh <host> --machine-only <Hostname>
```
`--ssh` works for personal machines too (without `--machine-only`): 1Password
approves on the machine you run it from.

## Day to day

- `switch` on any machine, locally or over SSH: it fetches both repositories,
  builds with the local `nixos-config` checkout when that is ahead of the
  private lock, and asks for sudo only to activate. `switch --dry-run` shows
  what it would do.
- Push this repository's `main`: the private lock follows within minutes.

## Secrets

[sops-nix](https://github.com/Mic92/sops-nix) with age keys derived from SSH
keys in 1Password (`~/.config/sops/age/keys.txt` holds both):

| Key | 1Password | Decrypts |
|---|---|---|
| personal | vault and item `Personal-Machine` | `secrets/personal/`, shared by all personal machines |
| machine | vault and item `<Hostname>` | secrets for that machine only, e.g. `secrets/server/` |

Recipients are in `.sops.yaml`. After changing them, run
`sops updatekeys <file>` for each affected file.

# Structure

Configurations are split into machine, system, and user configuration. `mkSystem`
loads this repository plus any roots passed through `extraLayers`, such as a
private repository:

```nix
nixos-config.mkSystem "Nicks-MacBook-Air-0" {
  system = "aarch64-darwin";
  user = "nick";
  isDarwin = true;
  extraLayers = [ ./. ];
  extraSpecialArgs.privateInputs = inputs;
}
```

Each root may contain `machines/`, `systems/`, and `users/<user>/`. Entry files
are selected independently in each root and composed in the same module
evaluation. A private entry does not replace or need to import the public entry.

**Machines** represent physical or virtual devices and located in `/machines`.
These configurations can have:

- shared configs for devices with similar purpose or where it makes sense, name
  them after purpose `server.nix`, device type, e.g. `darwin.nix` or combo `darwin-personal.nix`
- machine-specific configs for particular devices, name after hostname of the device
- hardware-specific configs for machines running NixOS. Put these configurations
  into `/machines/hardware/` directory and import them into your machine config.

For each root, `mkSystem` loads `machines/<machine>.nix` if it exists. At least
one root must provide this file. Shared machine and hardware files are loaded
only through explicit `imports`.

**Systems** represent OS-level or architecture-level configurations located in `/systems`.
These configurations can have:

- shared configs for all systems named `shared.nix` by default
- shared configs by system type named `[darwin|nixos].nix`
- By architecture and OS named `[system]-[hostname].nix`, e.g. `aarch64-darwin-Nicks-MacBook-Air-0.nix`
- By system type named `[darwin|nixos]-[hostname].nix`

**Users** represent user-level configurations located in `/users`.
Each user's directory, `/users/<user>/`, follows the same entry-file selection
rules as `systems/` and supplies Home Manager configuration for that user.

## Entry-file selection

Within each root, `mkSystem` independently selects the first existing file from
each of `systems/` and `users/<user>/`, using this order:

1. `<system>-<machine>.nix`, e.g. `aarch64-darwin-Nicks-MacBook-Air-0.nix`
2. `<systemType>-<machine>.nix`, e.g. `darwin-Nicks-MacBook-Air-0.nix`
3. `<systemType>.nix`, where `systemType` is `darwin` when `isDarwin = true`, otherwise `nixos`
4. `shared.nix`

Each directory contributes zero or one entry file. A missing directory or no
matching file contributes nothing. The selected entry owns its internal imports:
less specific files are not loaded automatically.

For example, if a private root contains both `systems/darwin.nix` and
`systems/darwin-Nicks-MacBook-Air-0.nix`, only the machine-specific entry is
selected for that machine. To include the private Darwin defaults, that entry
must contain:

```nix
{
  imports = [ ./darwin.nix ];
  # Machine-specific private settings go here.
}
```

The public root's entry is selected separately and still participates. The same
rule applies to user entries and to every additional root in `extraLayers`.

## Merging layers

Selection specificity chooses entry files; it does not assign option priorities.
Later roots do not automatically override earlier ones, and root order does not
guarantee public-first concatenation of lists or text. All selected modules use
the standard Nix module merge rules:

- Use `lib.mkDefault` for preferences that ordinary definitions may override.
- Use `lib.mkForce` to deliberately override ordinary definitions of an option.
- Use `lib.mkBefore` or `lib.mkAfter` when the order of merged lists or text matters.
- Use `lib.mkMerge` to combine definitions, without giving later definitions precedence.

Conflicting scalar definitions at the same priority can produce an evaluation
error; being in a private or more specific entry file does not resolve that conflict.
