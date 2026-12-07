# This function creates a NixOS system based on our VM setup for a
# particular architecture.
{
  overlays,
  nixpkgs,
  inputs,
  ...
}:

machine:
{
  system,
  user,
  isDarwin ? false,
  isWSL ? false,
  # Extra config roots layered on top of this repo, e.g. nixos-config-private
  # passes [ ./. ]. Each root may mirror this repo's machines/, systems/ and
  # users/ layout. Each root contributes its own entry files; selecting a
  # private entry does not exclude the public entry. See README.md for the
  # selection contract. Option values merge using normal module priorities.
  extraLayers ? [ ],
  # Extra module arguments for system and home-manager modules, e.g.
  # { privateInputs = inputs; } so a layer's modules can reach its own inputs.
  # `inputs` always refers to this repo's inputs.
  extraSpecialArgs ? { },
  # Roles such as [ "personal" ] or [ "server" ]. For each role, every layer's
  # machines/, systems/ and users/<user>/ contribute <role>.nix and
  # <systemType>-<role>.nix when they exist, e.g. darwin-personal.nix.
  roles ? [ ],
}:
let
  inherit (nixpkgs) lib;

  systemType = if isDarwin then "darwin" else "nixos";

  isLinux = !isDarwin && !isWSL;
  isNixOS = !isDarwin;

  # Enumerate this repo first, then the extra roots. This order does not give
  # later roots higher override priority or guarantee public-first list/text
  # merging. Use mkDefault/mkForce for priority and mkBefore/mkAfter for order.
  layers = [ ../. ] ++ extraLayers;

  existing = builtins.filter builtins.pathExists;

  # The most specific host file in loc, as a list with zero or one items:
  # e.g. aarch64-darwin-Nicks-MacBook-Air-0.nix, else darwin-Nicks-MacBook-Air-0.nix.
  hostFile =
    loc:
    lib.take 1 (existing [
      (loc + "/${system}-${machine}.nix")
      (loc + "/${systemType}-${machine}.nix")
    ]);

  # The baselines in loc, loaded on every host when they exist. A host file
  # doesn't need to import them.
  typeFile = loc: existing [ (loc + "/${systemType}.nix") ];
  sharedFile = loc: existing [ (loc + "/shared.nix") ];

  # The files for roles rs in loc, e.g. darwin-personal.nix and personal.nix.
  roleFilesFor =
    rs: loc:
    lib.concatMap (
      role:
      existing [
        (loc + "/${systemType}-${role}.nix")
        (loc + "/${role}.nix")
      ]
    ) rs;
  roleFiles = roleFilesFor roles;

  # files wrapped in depth levels of imports. The module system loads a file
  # once, at its shallowest import, and that depth sets its place in the merge
  # order of lists and text. Loading baselines and roles deeper than host files
  # usually import them keeps a file a host already imports in its place.
  # No depth gives priority; use mkDefault/mkForce for that.
  nested = depth: files: if depth == 0 then files else [ { imports = nested (depth - 1) files; } ];

  # The files a directory contributes across all layers: each layer's host
  # file (or, without one, its darwin.nix/nixos.nix, else shared.nix), then
  # every layer's baselines and role files, nested like the usual import
  # chain: host file, darwin.nix/nixos.nix, shared.nix, role files.
  fromLayers =
    dir:
    let
      locs = map (root: root + "/${dir}") layers;
      entry = loc: lib.take 1 (hostFile loc ++ typeFile loc ++ sharedFile loc);
    in
    lib.concatMap entry locs
    ++ nested 1 (lib.concatMap typeFile locs)
    ++ nested 2 (lib.concatMap sharedFile locs)
    ++ nested 3 (lib.concatMap roleFiles locs);

  # Roles without a file in any layer, so a misspelled role fails instead of
  # loading nothing.
  missingRoles = builtins.filter (
    role:
    lib.all (dir: lib.concatMap (root: roleFilesFor [ role ] (root + "/${dir}")) layers == [ ]) [
      "machines"
      "systems"
      "users/${user}"
    ]
  ) roles;

  # Machine specific configuration, equivalent to
  # NixOS configuration.nix and hardware-configuration.nix
  machineFiles = existing (map (root: root + "/machines/${machine}.nix") layers);
  machineConfigs = machineFiles ++ nested 3 (lib.concatMap (root: roleFiles (root + "/machines")) layers);

  # OS configuration
  systemConfigs = fromLayers "systems";

  # Home configuration
  homeConfigs = fromLayers "users/${user}";

  # Module libraries: every layer's modules/<kind>/default.nix, loaded on every
  # machine of that kind, like nixpkgs' module-list.nix plus extraModules.
  # Unlike the config files above, these are not chosen per machine, so a
  # module must declare its options unconditionally and keep its config behind
  # `lib.mkIf cfg.enable`. Home Manager modules load on every platform; gate
  # platform specific config with `lib.mkIf pkgs.stdenv.hostPlatform.isDarwin`
  # and platform-only modules with `lib.hm.assertions.assertPlatform`.
  layerModules =
    kind:
    map (root: root + "/modules/${kind}") (
      builtins.filter (root: builtins.pathExists (root + "/modules/${kind}/default.nix")) layers
    );

  # NixOS vs nix-darwin functions
  systemFunc = if isDarwin then inputs.nix-darwin.lib.darwinSystem else nixpkgs.lib.nixosSystem;
in
assert lib.assertMsg (machineFiles != [ ]) "mkSystem: no machines/${machine}.nix in any layer";
assert lib.assertMsg (
  missingRoles == [ ]
) "mkSystem: no file for role ${toString missingRoles} in machines/, systems/ or users/${user}/ of any layer";
systemFunc {
  inherit system;
  specialArgs = {
    inherit inputs;
  }
  // extraSpecialArgs;
  modules = [

    # -------------------------------------------------------------------------
    # MODULE DEFINITIONS
    # -------------------------------------------------------------------------

    # WSL-specific modules
    (if isWSL then { imports = [ inputs.nixos-wsl.nixosModules.wsl ]; } else { })
    # Linux-specific modules
    (if isLinux then { imports = [ ]; } else { })
    # Darwin-specific modules and configuration
    (
      if isDarwin then
        {
          imports = [
            # Third-party nix-darwin modules
            inputs.nix-homebrew.darwinModules.nix-homebrew
            inputs.darwin-custom-icons.darwinModules.default
            inputs.sops-nix.darwinModules.sops
            inputs.home-manager.darwinModules.home-manager
            inputs.determinate.darwinModules.default
          ]
          # My custom nix-darwin modules, from every layer
          ++ layerModules "darwin";
        }
      else
        { }
    )
    # NixOS-specific modules and configuration
    (
      if isNixOS then
        {
          imports = [
            # Third-party NixOS modules
            inputs.sops-nix.nixosModules.sops
            inputs.home-manager.nixosModules.home-manager
          ]
          # My custom NixOS modules, from every layer
          ++ layerModules "nixos";
        }
      else
        { }
    )

    # -------------------------------------------------------------------------
    # MODULE CONFIGURATIONS
    # -------------------------------------------------------------------------

    # Shared configuration across all systems and machines
    {
      nixpkgs = {
        overlays = overlays;
        # Allow unfree packages.
        config.allowUnfree = true;
        # The platform the configuration will be used on.
        hostPlatform = system;
      };
      home-manager = {
        backupFileExtension = "hm-backup";
        useGlobalPkgs = true;
        useUserPackages = true;
        sharedModules = [
          inputs.direnv-instant.homeModules.direnv-instant
        ]
        # My custom Home Manager modules, from every layer
        ++ layerModules "home-manager";
        extraSpecialArgs = {
          inherit
            inputs
            machine
            system
            isWSL
            user
            ;
        }
        // extraSpecialArgs;
        # Contribute each layer's Home Manager entry as a separate definition.
        # mkMerge combines definitions; it does not make later entries win.
        # Use explicit option priorities and ordering where needed.
        users.${user} = lib.mkMerge homeConfigs;
      };
    }
  ]
  # Machine-specific configuration e.g. configuration.nix and hardware-configuration.nix
  ++ machineConfigs
  # OS-specific configuration
  ++ systemConfigs
  ++ [
    # We expose some extra arguments so that our modules can parameterize
    # better based on these values.
    {
      _module.args = {
        inherit
          machine
          system
          isWSL
          user
          ;
      };
    }
  ];
}
