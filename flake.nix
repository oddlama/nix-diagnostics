{
  description = "Structured diagnostics and source-aware rendering for pure Nix";
  nixConfig.extra-experimental-features = [ "pipe-operators" ];

  inputs = { };

  outputs =
    { self }:
    let
      diagnostics = import ./src;
      testReport = import ./tests { inherit diagnostics; };
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
    in
    {
      lib = diagnostics;

      inherit testReport;

      apps = builtins.listToAttrs (
        builtins.map (system: {
          name = system;
          value.showcase = {
            type = "app";
            program = "${self}/showcase";
            meta.description = "Render a tour of nix-diagnostics with ANSI color";
          };
        }) systems
      );

      test = if testReport.ok then "ok\n" else throw "nix-diagnostics tests failed; inspect .#testReport";
    };
}
