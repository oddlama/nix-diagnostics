{ diagnostics }:
let
  d = diagnostics;
  report = d.report.make {
    # Native constructors admit these unused sources. Re-admitting the complete
    # canonical value as foreign input would instead replace it with a limit
    # error, which must not be emitted as if it were the original warning.
    sources = builtins.genList (
      i:
      d.source.make {
        id = "source-${toString i}";
        name = "source-${toString i}";
      }
    ) (d.report.admissionLimits.maxSources + 1);
    diagnostics = [
      (d.warning {
        code = "process.native-report";
        message = "native constructors retain their admission boundary";
      })
    ];
  };
in
d.guardOf {
  inherit report;
  value = 42;
}
