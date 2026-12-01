{
  description = "Invocateur: summon coding agents in Herdr from GitHub comments";

  inputs = {
    nixpkgs.url = "nixpkgs/nixos-unstable";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    self,
    nixpkgs,
    rust-overlay,
  }: let
    forAllSystems = nixpkgs.lib.genAttrs [
      "x86_64-linux"
      "aarch64-linux"
      "aarch64-darwin"
    ];
    pkgsFor = system:
      import nixpkgs {
        inherit system;
        overlays = [rust-overlay.overlays.default];
      };
    toolchainFor = pkgs: pkgs.rust-bin.fromRustupToolchainFile ./rust-toolchain.toml;
  in {
    packages = forAllSystems (system: let
      pkgs = pkgsFor system;
      toolchain = toolchainFor pkgs;
      rustPlatform = pkgs.makeRustPlatform {
        cargo = toolchain;
        rustc = toolchain;
      };
    in {
      invocateur = pkgs.callPackage ./package.nix {inherit rustPlatform;};
      default = self.packages.${system}.invocateur;
    });

    homeManagerModules = {
      default = import ./nix/home-manager.nix;
      invocateur = self.homeManagerModules.default;
    };

    checks = forAllSystems (system: {
      invocateur = self.packages.${system}.invocateur;
    });

    formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.alejandra);

    devShells = forAllSystems (system: let
      pkgs = pkgsFor system;
    in {
      default = pkgs.mkShell {
        packages = with pkgs; [
          (toolchainFor pkgs)
          gcc
          gh
          git
          alejandra
          actionlint
          shellcheck
        ];
      };
    });
  };
}
