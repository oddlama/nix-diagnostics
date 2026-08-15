{
  description = "Structured diagnostics and source-aware rendering for pure Nix";
  nixConfig.extra-experimental-features = [ "pipe-operators" ];

  inputs = { };

  outputs =
    _inputs:
    let
      diagnostics = import ./src;
      testReport = import ./tests { inherit diagnostics; };
    in
    {
      lib = diagnostics;

      inherit testReport;

      test = if testReport.ok then "ok\n" else throw "nix-diagnostics tests failed; inspect .#testReport";
    };
}
