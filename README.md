# System Configurations via Nix
This repository contains my system configurations based on Nix.
Originally my intention was to configure NixOS, I still haven't got to it
and currently this repository only provides configurations for macOS (Darwin).

# Setup macOS (Darwin)
If you are interested in setting up macOS via Nix feel free to use this
repository but keep in mind that it highly specific to my setup and may not
perfectly suit your needs.

1. Install Apple Developer Tools by running `xcode-select --install`
if you haven't done it yet.
2. Install Nix with some Nix installer
([nix-installer](https://nixos.org/download/),
[Determinate Nix Installer](https://github.com/DeterminateSystems/nix-installer), etc.)
to get `nix` CLI with Flake support.
3. Clone this repository
4. Run `nix run nix-darwin -- switch --flake .` to build and switch to the configuration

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
