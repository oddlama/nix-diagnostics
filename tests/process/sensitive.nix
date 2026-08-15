{ diagnostics }:
let
  source = diagnostics.source.inline {
    name = "secret.nix";
    snippets = "location-only";
    content = "password = TOPSECRET;\n";
  };
  problem =
    diagnostics.diagnostic.withLabel
      (diagnostics.label.primary {
        inherit source;
        span = diagnostics.span.point {
          line = 1;
          column = 12;
        };
        message = "invalid secret";
      })
      (
        diagnostics.error {
          code = "process.sensitive";
          message = "sensitive value is invalid";
        }
      );
in
diagnostics.guard {
  report = diagnostics.report.fromList [ problem ];
  value = 42;
}
