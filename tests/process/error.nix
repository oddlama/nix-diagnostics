{ diagnostics }:
let
  source = diagnostics.source.inline {
    name = "process-test.nix";
    content = "broken = true;\n";
  };
  problem = diagnostics.diagnostic.withHelp "fix the process test" (
    diagnostics.diagnostic.withLabel
      (diagnostics.label.primary {
        inherit source;
        span = diagnostics.span.range {
          start = {
            line = 1;
            column = 1;
          };
          end = {
            line = 1;
            column = 7;
          };
        };
        message = "declared here";
      })
      (
        diagnostics.error {
          code = "process.error";
          message = "process-level error";
        }
      )
  );
in
diagnostics.guard {
  report = diagnostics.report.fromList [
    problem
    (diagnostics.error {
      code = "process.second-error";
      message = "independent second error";
    })
  ];
  value = 42;
}
