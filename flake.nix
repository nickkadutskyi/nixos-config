#   nix run nix-darwin -- switch --flake "path:$(readlink -f ~/.config/nixpkgs)"
# To update nix-darwin system configurations after changing, run in the flake dir:
#   darwin-rebuild switch --flake path:~/.config/nixpkgs

{
  description = "Default user environment packages";
  inputs = {
    # Primary nixpkgs source for the system
    nixpkgs.url = "github:NixOs/nixpkgs/nixpkgs-unstable";

    # NixOS like configuration for macOS
    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Keep nix-src's own nixpkgs pin so its package matches Determinate's
    # binary cache. This input ships nix and nix-daemon, not determinate-nixd.
    nix-src.url = "https://flakehub.com/f/DeterminateSystems/nix-src/3";

    # Cross-platform user specific configuration for home directories
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    brew-src = {
      url = "github:Homebrew/brew/7.0.25";
      flake = false;
    };

    # Manages Homebrew on macOS
    nix-homebrew = {
      # Fork with the fix that embeds brew's version for Homebrew 7.0.0+.
      # Switch back to github:zhaofengli/nix-homebrew once it's merged:
      # https://github.com/zhaofengli/nix-homebrew/pull/206
      url = "github:nickkadutskyi/nix-homebrew/fix-version-brew-7";
      inputs.brew-src.follows = "brew-src";
      # it doesn't have nixpkgs input so no need for follows here
      # inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative Homebrew Tap management
    homebrew-core = {
      url = "github:homebrew/homebrew-core";
      flake = false;
    };
    homebrew-cask = {
      url = "github:homebrew/homebrew-cask";
      flake = false;
    };
    nickkadutskyi-homebrew-cask = {
      url = "github:nickkadutskyi/homebrew-cask";
      flake = false;
    };
    dunglas-homebrew-frankenphp = {
      url = "github:dunglas/homebrew-frankenphp";
      flake = false;
    };
    shivammathur-homebrew-php = {
      url = "github:shivammathur/homebrew-php";
      flake = false;
    };
    shivammathur-homebrew-extensions = {
      url = "github:shivammathur/homebrew-extensions";
      flake = false;
    };
    ampcode-homebrew-tap = {
      url = "github:ampcode/homebrew-tap";
      flake = false;
    };

    # Sets custom icons on macOS
    darwin-custom-icons.url = "github:ryanccn/nix-darwin-custom-icons";

    # Encrypts secrets
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Nightly Neovim as pkgs.neovim-nightly, see overlays below. No nixpkgs
    # follows: its cached build uses the overlay's own nixpkgs, so following
    # ours would build Neovim locally. Cachix drops builds nobody downloads,
    # so update this pin every week or two to keep it cached.
    neovim-nightly-overlay.url = "github:nix-community/neovim-nightly-overlay";

    # Latest Opencode dev build
    # opencode = {
    #   url = "github:anomalyco/opencode";
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };
    # Coding agents and AI apps built by numtide. No nixpkgs follows:
    # cache.numtide.com has builds made with its own nixpkgs, so following
    # ours would build them locally.
    llm-agents.url = "github:numtide/llm-agents.nix";

    # Keep the release’s own nixpkgs pin to match the upstream binary cache.
    # Its devtools input only supplies Go, which builds to the same path
    # from xilo's nixpkgs, so following it saves a nixpkgs download. When
    # bumping the tag, check that xilo's store path stays the same; if it
    # changes, drop the follows so xilos.dev still serves the build.
    xilo = {
      url = "github:stubbedev/xilo/v2.0.5";
      inputs.devtools.inputs.nixpkgs.follows = "xilo/nixpkgs";
    };

    # Nix linter and language server for Neovim, not in nixpkgs yet. It has no
    # binary cache, so it builds locally. fenix is only for its Zed extension.
    nib = {
      url = "github:manic-systems/nib";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.fenix.follows = "";
    };

    # Ladybird's official AppImage for x86_64 Linux; the Macs use Homebrew.
    # Its CI tests each release in a NixOS VM before it moves to it.
    ladybird = {
      url = "github:BenJGadd/ladybird-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Runs NixOS as a WSL distro, where Windows provides the kernel and boot
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Env management
    direnv-instant = {
      url = "github:Mic92/direnv-instant";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs =
    {
      self,
      nixpkgs,
      # nixpkgs-master,
      ...
    }@inputs:
    let
      overlays = [
        # Local packages from ./pkgs as pkgs.<name>
        (import ./pkgs)
        (final: prev: {
          xilo = inputs.xilo.packages.${final.stdenv.hostPlatform.system}.default;
          nib = inputs.nib.packages.${final.stdenv.hostPlatform.system}.default;
        })
        # Nightly Neovim, downloaded from nix-community.cachix.org instead of
        # built. The overlay's CI builds `checks.<system>.neovim`, which is the
        # same derivation as this package since the overlay relocked its dev
        # lock: https://github.com/nix-community/neovim-nightly-overlay/issues/1405
        (final: prev: {
          neovim-nightly = inputs.neovim-nightly-overlay.packages.${final.stdenv.hostPlatform.system}.default;
        })
      ];
      mkSystem = import ./lib/mksystem.nix {
        inherit
          overlays
          nixpkgs
          inputs
          ;
      };
    in
    {
      inherit mkSystem;

      # `nix fmt` formats every .nix file the way Neovim does: conform runs
      # nixfmt with -w taken from max_line_length in .editorconfig, which is
      # 120 here (Neovim reads it even though the line is commented out).
      # nixos-config-private reuses this, so both repos share one nixfmt.
      formatter = nixpkgs.lib.genAttrs [ "aarch64-darwin" "x86_64-linux" ] (
        system:
        nixpkgs.legacyPackages.${system}.nixfmt-tree.override {
          settings.formatter.nixfmt.options = [
            "-w"
            "120"
          ];
        }
      );
      # Setup and SOPS tools, also installed on personal machines, e.g.
      #   nix run github:nickkadutskyi/nixos-config#sops-enroll -- --check
      packages = nixpkgs.lib.genAttrs [ "aarch64-darwin" "x86_64-linux" ] (
        system:
        let
          pkgs = import nixpkgs {
            inherit system overlays;
            config.allowUnfree = true;
          };
        in
        {
          inherit (pkgs)
            personal-setup
            sops-edit
            sops-enroll
            xilo
            ;
        }
      );
      darwinConfigurations.mba0 = mkSystem "mba0" {
        roles = [ "personal" ];
        system = "aarch64-darwin";
        user = "nick";
        isDarwin = true;
      };
      nixosConfigurations.mba1 = mkSystem "mba1" {
        roles = [ "personal" ];
        system = "x86_64-linux";
        user = "nick";
      };
      darwinConfigurations.mini0 = mkSystem "mini0" {
        roles = [ "personal" ];
        system = "aarch64-darwin";
        user = "nick";
        isDarwin = true;
      };
      nixosConfigurations.kb-rog0-wsl = mkSystem "kb-rog0-wsl" {
        system = "x86_64-linux";
        user = "nick";
        isWSL = true;
      };
    };
}
