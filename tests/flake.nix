{
  description = "Development, test, and showcase support for nix-diagnostics";

  nixConfig.extra-experimental-features = [ "pipe-operators" ];

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems =
        function:
        builtins.listToAttrs (
          builtins.map (system: {
            name = system;
            value = function system;
          }) systems
        );
      project = ../.;
      diagnostics = import ../src;
      testReport = import ./default.nix { inherit diagnostics; };
      failedNames = builtins.map (case: case.name) (builtins.filter (case: !case.ok) testReport.tests);
      test =
        if testReport.ok then
          "ok\n"
        else
          throw ''
            nix-diagnostics expression tests failed:
              ${builtins.concatStringsSep "\n  " failedNames}'';
      showcaseReport = import ../examples/showcase.nix { inherit diagnostics; };
      showcaseText = ''
        nix-diagnostics showcase (ANSI color, 120 columns)

        ${diagnostics.render.ansi showcaseReport}
      '';
      supportFor =
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          expressionTests = pkgs.writeShellScript "nix-diagnostics-expression-tests" ''
            exec ${pkgs.nix}/bin/nix --accept-flake-config eval --raw 'path:${project}?dir=tests#test'
          '';
          processTests = pkgs.writeShellScript "nix-diagnostics-process-tests" ''
            export PATH=${
              pkgs.lib.makeBinPath [
                pkgs.coreutils
                pkgs.nix
              ]
            }
            exec ${project}/tests/process/run.sh
          '';
          showcase = pkgs.writeShellScript "nix-diagnostics-showcase" ''
            printf '%s\n' ${pkgs.lib.escapeShellArg showcaseText}
          '';
          formatCheck = pkgs.writeShellScript "nix-diagnostics-format-check" ''
            export PATH=${
              pkgs.lib.makeBinPath [
                pkgs.findutils
                pkgs.nixfmt
              ]
            }
            exec find "''${1:-.}" -name '*.nix' -not -path '*/.git/*' -exec nixfmt --check {} +
          '';
          benchmark = pkgs.writeShellScript "nix-diagnostics-benchmark" ''
            export PATH=${
              pkgs.lib.makeBinPath [
                pkgs.nix
                pkgs.python3
                pkgs.time
              ]
            }
            exec ${project}/benchmarks/run.py "$@"
          '';
        in
        {
          inherit
            benchmark
            expressionTests
            formatCheck
            processTests
            showcase
            ;
        };
    in
    {
      inherit test testReport;

      packages = forAllSystems (
        system:
        let
          support = supportFor system;
        in
        {
          inherit (support)
            benchmark
            expressionTests
            formatCheck
            processTests
            showcase
            ;
          default = support.expressionTests;
        }
      );

      apps = forAllSystems (
        system:
        let
          support = supportFor system;
          app = description: executable: {
            type = "app";
            program = "${executable}";
            meta = { inherit description; };
          };
        in
        {
          test = app "Run expression tests with upstream Nix" support.expressionTests;
          format-check = app "Check Nix formatting with the pinned formatter" support.formatCheck;
          process-tests = app "Run evaluator-level process tests" support.processTests;
          showcase = app "Render the ANSI diagnostics showcase" support.showcase;
          benchmark = app "Profile nix-diagnostics evaluator workloads" support.benchmark;
        }
      );
    };
}
