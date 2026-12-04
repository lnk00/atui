{
  description = "atui: Grok Bot ACP agent and terminal ACP client, in Odin";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # The spec needs dev-2026-12 or later: core:crypto/tls verifies server
      # certificates since 2026-11-28. nixpkgs ships dev-2026-11a.
      # Drop this override once nixpkgs catches up.
      odinFor =
        pkgs:
        pkgs.odin.overrideAttrs (_: rec {
          version = "dev-2026-12";
          src = pkgs.fetchFromGitHub {
            owner = "odin-lang";
            repo = "Odin";
            tag = version;
            hash = "sha256-vtEJDHyL4KaWIBpb34ASsuxYTCMrytqBqAgBq4C8IRc=";
          };
        });
    in
    {
      packages = forAllSystems (pkgs: {
        odin = odinFor pkgs;
      });

      devShells = forAllSystems (
        pkgs:
        let
          odin = self.packages.${pkgs.stdenv.hostPlatform.system}.odin;
        in
        {
          default = pkgs.mkShell {
            packages = [
              odin
              pkgs.ols
              pkgs.just
            ];
            # ols resolves core:/vendor: from ODIN_ROOT; point it at the pinned compiler.
            ODIN_ROOT = "${odin}/share";
          };
        }
      );

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
