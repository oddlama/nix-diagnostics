{
  description = "Development and CI tooling for nix-diagnostics";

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

      # Every tool locates the repository at run time through
      # NIX_DIAGNOSTICS_ROOT, defaulting to the working directory. Nothing here
      # reads `../`, so this flake stays addressable as `path:./tests` on every
      # supported evaluator: Nix before 2.25 rejects `dir` on `path:` flake
      # references and Lix rejects it on `git:` ones, leaving no spelling of
      # `?dir=tests` that works everywhere.
      locateRoot = ''
        root="$(cd "''${NIX_DIAGNOSTICS_ROOT:-.}" && pwd)"
        if [ ! -e "$root/src/default.nix" ]; then
          echo "not a nix-diagnostics checkout: $root" >&2
          echo "set NIX_DIAGNOSTICS_ROOT or run from the repository root" >&2
          exit 1
        fi
      '';

      supportFor =
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          expressionTests = pkgs.writeShellScript "nix-diagnostics-expression-tests" ''
            ${locateRoot}
            exec ${pkgs.nix}/bin/nix \
              --extra-experimental-features "nix-command pipe-operators" \
              eval --impure --raw \
              --expr "(import $root/tests { diagnostics = import $root/src; }).status"
          '';
          processTests = pkgs.writeShellScript "nix-diagnostics-process-tests" ''
            ${locateRoot}
            export PATH=${
              pkgs.lib.makeBinPath [
                pkgs.bash
                pkgs.coreutils
                pkgs.gnugrep
                pkgs.gnused
                pkgs.nix
              ]
            }
            exec "$root/tests/process/run.sh"
          '';
          formatCheck = pkgs.writeShellScript "nix-diagnostics-format-check" ''
            ${locateRoot}
            export PATH=${
              pkgs.lib.makeBinPath [
                pkgs.findutils
                pkgs.nixfmt
              ]
            }
            exec find "$root" -name '*.nix' -not -path '*/.git/*' -exec nixfmt --check {} +
          '';
          benchmark = pkgs.writeShellScript "nix-diagnostics-benchmark" ''
            ${locateRoot}
            export PATH=${
              pkgs.lib.makeBinPath [
                pkgs.nix
                pkgs.python3
                pkgs.time
              ]
            }
            exec "$root/benchmarks/run.py" "$@"
          '';
        in
        {
          inherit
            benchmark
            expressionTests
            formatCheck
            processTests
            ;
        };
    in
    {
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
          benchmark = app "Profile nix-diagnostics evaluator workloads" support.benchmark;
        }
      );
    };
}
