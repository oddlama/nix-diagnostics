{ diagnostics }:
let
  d = diagnostics;
  count = d.report.graphLimits.maxDepth + 2;
  report = d.report.make {
    roots = [ "warning-0" ];
    diagnostics = builtins.genList (
      i:
      d.warning {
        id = "warning-${toString i}";
        message = "deep warning";
        causes = if i + 1 < count then [ "warning-${toString (i + 1)}" ] else [ ];
      }
    ) count;
  };
in
d.guard {
  inherit report;
  emitWarnings = false;
  value = builtins.abort "INCOMPLETE_GUARD_FORCED_PAYLOAD";
}
