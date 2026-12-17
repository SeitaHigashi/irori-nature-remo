{
  description = "irori-nature-remo: Nature Remo appliances for irori";

  inputs.irori.url = "github:SeitaHigashi/irori";
  inputs.nixpkgs.follows = "irori/nixpkgs";

  outputs = { self, irori, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in {
      # home-manager (with irori.homeManagerModules.default):
      #   programs.irori.plugins = [ irori-nature-remo.packages.${pkgs.system}.default ];
      packages = forAll (pkgs: {
        default = irori.lib.mkPlugin {
          inherit pkgs;
          id = "nature-remo";
          src = nixpkgs.lib.cleanSourceWith {
            src = self;
            filter = path: _: !(builtins.elem (baseNameOf path) [ "flake.nix" "flake.lock" ".git" ".github" ]);
          };
        };
      });
    };
}
