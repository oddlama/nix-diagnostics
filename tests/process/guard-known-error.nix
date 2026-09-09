{ diagnostics }:
let
  d = diagnostics;
  report = d.report.fromList (
    (builtins.genList (
      i:
      d.warning {
        id = "warning-${toString i}";
        message = "wide warning";
        related = builtins.genList (_: "warning-0") 4096;
      }
    ) 8)
    ++ [
      (d.error {
        code = "process.must-block";
        message = "known error after wide warnings";
      })
    ]
  );
in
d.guard {
  inherit report;
  emitWarnings = false;
  value = builtins.abort "KNOWN_ERROR_GUARD_FORCED_PAYLOAD";
}
