{
  description = "A NixOS configuration for https://github.com/negz's machines";

  inputs = {
    nixpkgs-master = {
      url = "github:nixos/nixpkgs/master";
    };

    # MacOS
    nixpkgs-darwin = {
      url = "github:nixos/nixpkgs/nixpkgs-26.05-darwin";
    };
    nixpkgs-unstable = {
      url = "github:nixos/nixpkgs/nixpkgs-unstable";
    };
    darwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs-darwin";
    };
    hm-darwin = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs-darwin";
    };

    # NixOS
    nixos = {
      url = "github:nixos/nixpkgs/nixos-26.05";
    };
    nixos-unstable = {
      url = "github:nixos/nixpkgs/nixos-unstable";
    };
    hm-nixos = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixos";
    };
    disko = {
      url = "github:nix-community/disko/latest";
      inputs.nixpkgs.follows = "nixos";
    };
  };

  nixConfig = {
    extra-substituters = [
      "https://nix-community.cachix.org"
      "https://numtide.cachix.org"
      "https://cache.nixos-cuda.org"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
      "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
    ];
  };

  outputs =
    {
      self,
      nixpkgs-master,

      nixpkgs-darwin,
      nixpkgs-unstable,
      darwin,
      hm-darwin,

      nixos,
      nixos-unstable,
      hm-nixos,
      disko,

    }:
    let
      darwin-overlays = [
        # Allow configurations to use pkgs.unstable.<package-name>.
        (final: prev: {
          unstable = import nixpkgs-unstable {
            system = prev.stdenv.hostPlatform.system;
            config.allowUnfree = true;
          };
          # Allow configurations to use pkgs.master.<package-name>.
          master = import nixpkgs-master {
            system = prev.stdenv.hostPlatform.system;
            config.allowUnfree = true;
          };
        })
      ];
      nixos-overlays = [
        # Allow configurations to use pkgs.unstable.<package-name>.
        (final: prev: {
          unstable = import nixos-unstable {
            system = prev.stdenv.hostPlatform.system;
            config.allowUnfree = true;
          };
          # Allow configurations to use pkgs.master.<package-name>.
          master = import nixpkgs-master {
            system = prev.stdenv.hostPlatform.system;
            config.allowUnfree = true;
          };
        })
        # Home Manager wraps the unstable Neovim and plugins with
        # pkgs.wrapNeovimUnstable. Stable's wrapper expects the desktop file
        # Neovim used before 0.13, so it can't wrap unstable's Neovim. Take
        # Neovim and its wrapper from unstable so they always match.
        (final: prev: {
          neovim-unwrapped = final.unstable.neovim-unwrapped;
          wrapNeovimUnstable = final.unstable.wrapNeovimUnstable;
        })
        # The guest tools want to match the Parallels Desktop version running on
        # the host. nixpkgs is still on 26.4.1, so pin 27.0.0 ourselves. Drop
        # this once nixpkgs catches up.
        (final: prev: {
          prl-tools = prev.prl-tools.overrideAttrs (finalAttrs: _prevAttrs: {
            version = "27.0.0-58628";
            src = prev.fetchurl {
              url = "https://download.parallels.com/desktop/v27/${finalAttrs.version}/ParallelsDesktop-${finalAttrs.version}.dmg";
              hash = "sha256-WH3Ivc+ahWzlAbBpjlh37yUtSCIb27TqvxJmrR1Rq+8=";
            };
          });
        })
      ];
    in
    {
      darwinConfigurations = {
        bugg = darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          modules = [
            { nixpkgs.overlays = darwin-overlays; }
            ./hosts/bugg/configuration.nix
            hm-darwin.darwinModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.negz = import ./users/negz/configuration.nix;
            }
          ];
        };
        rake = darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          modules = [
            { nixpkgs.overlays = darwin-overlays; }
            ./hosts/rake/configuration.nix
            hm-darwin.darwinModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.negz = import ./users/negz/configuration.nix;
            }
          ];
        };
      };
      homeConfigurations = {
        spindle = hm-nixos.lib.homeManagerConfiguration {
          pkgs = import nixos {
            system = "x86_64-linux";
            overlays = nixos-overlays;
            config.allowUnfree = true;
          };
          modules = [
            ./users/negz/configuration.nix
            ./users/negz/spindle.nix
          ];
        };
      };
      nixosConfigurations = {
        mael = nixos.lib.nixosSystem {
          system = "aarch64-linux";
          modules = [
            { nixpkgs.overlays = nixos-overlays; }
            ./hosts/mael/configuration.nix
            hm-nixos.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.negz = import ./users/negz/configuration.nix;
            }
          ];
        };
        dragnipur = nixos.lib.nixosSystem {
          system = "aarch64-linux";
          modules = [
            { nixpkgs.overlays = nixos-overlays; }
            ./hosts/dragnipur/configuration.nix
            hm-nixos.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.negz = import ./users/negz/configuration.nix;
            }
          ];
        };
        bottle = nixos.lib.nixosSystem {
          system = "aarch64-linux";
          modules = [
            { nixpkgs.overlays = nixos-overlays; }
            disko.nixosModules.disko
            ./hosts/bottle/configuration.nix
            hm-nixos.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.negz = import ./users/negz/configuration.nix;
            }
          ];
        };
        roach = nixos.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [
            { nixpkgs.overlays = nixos-overlays; }
            ./hosts/roach/configuration.nix
            hm-nixos.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.negz = import ./users/negz/configuration.nix;
            }
          ];
        };
        tehol = nixos.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [
            { nixpkgs.overlays = nixos-overlays; }
            ./hosts/tehol/configuration.nix
            hm-nixos.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.users.negz = import ./users/negz/configuration.nix;
            }
          ];
        };
      };
    };
}
