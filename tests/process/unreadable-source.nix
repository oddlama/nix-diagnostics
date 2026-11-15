{ diagnostics }:
let
  sources = builtins.getEnv "NIX_DIAGNOSTICS_TEST_SOURCES";
  problem =
    name:
    diagnostics.diagnostic.withLabel
      (diagnostics.label.primary {
        source = diagnostics.source.file {
          path = "${sources}/${name}";
          inherit name;
        };
        span = diagnostics.span.point {
          line = 1;
          column = 1;
        };
        message = "declared here";
      })
      (
        diagnostics.error {
          code = "process.unreadable-source.${name}";
          message = "a declared path which is not a regular file";
        }
      );
in
diagnostics.guard {
  report = diagnostics.report.fromList (
    builtins.map problem [
      "directory"
      "directory-link"
      "regular-link.nix"
    ]
  );
  renderOptions.sourceLoading = "declared-files";
  value = 42;
}
