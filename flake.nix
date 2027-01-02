{
  description = "irori-nature-remo: Nature Remo appliances for irori";

  inputs.irori.url = "github:SeitaHigashi/irori";
  inputs.nixpkgs.follows = "irori/nixpkgs";

  outputs = { self, irori, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      id = "nature-remo";
      dev = pkgs: import ./dev.nix { inherit pkgs irori id; };
    in {
      # home-manager (with irori.homeManagerModules.default):
      #   programs.irori.plugins = [ irori-nature-remo.packages.${pkgs.system}.default ];
      packages = forAll (pkgs: {
        default = irori.lib.mkPlugin {
          inherit pkgs;
          inherit id;
          src = nixpkgs.lib.cleanSourceWith {
            src = self;
            filter = path: _: !(builtins.elem (baseNameOf path) [ "flake.nix" "flake.lock" "dev.nix" "dev-vm.nix" ".git" ".github" ]);
          };
        };
        qsdev = (dev pkgs).qsdev;
      });
      apps = forAll (pkgs: {
        qsdev = { type = "app"; program = "${(dev pkgs).qsdev}/bin/qsdev"; };
      });
      # `nix develop`: QML tools, python3, jq, `qsdev` (dev VM with this plugin mounted), plugin-lint.
      devShells = forAll (pkgs: { default = (dev pkgs).shell; });
    };
}
