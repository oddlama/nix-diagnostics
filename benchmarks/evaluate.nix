{
  workload ? "wide",
  phase ? "validate",
  scale ? 100,
  sourceBytes ? 4096,
}:
let
  diagnostics = import ../src;
  d = diagnostics;
  size = if builtins.isInt scale && scale > 0 then scale else 1;
  payloadSize = if builtins.isInt sourceBytes && sourceBytes > 0 then sourceBytes else 1;
  ids = prefix: builtins.genList (index: "${prefix}-${toString index}") size;

  wide = d.report.make {
    diagnostics = builtins.genList (
      index:
      d.error {
        id = "wide-${toString index}";
        code = "benchmark::wide";
        message = "independent failure ${toString index}";
      }
    ) size;
    roots = ids "wide";
  };

  deep = d.report.make {
    diagnostics = builtins.genList (
      index:
      d.error {
        id = "deep-${toString index}";
        code = "benchmark::deep";
        message = "causal node ${toString index}";
        causes = if index == 0 then [ ] else [ "deep-${toString (index - 1)}" ];
      }
    ) size;
    roots = [ "deep-${toString (size - 1)}" ];
  };

  shared = d.report.make {
    diagnostics = [
      (d.error {
        id = "shared-root";
        code = "benchmark::shared-root";
        message = "many branches are blocked";
        causes = ids "branch";
      })
      (d.error {
        id = "shared-leaf";
        code = "benchmark::shared-leaf";
        message = "shared underlying failure";
      })
    ]
    ++ builtins.genList (
      index:
      d.error {
        id = "branch-${toString index}";
        code = "benchmark::shared-branch";
        message = "branch ${toString index}";
        causes = [ "shared-leaf" ];
      }
    ) size;
    roots = [ "shared-root" ];
  };

  payload = builtins.concatStringsSep "" (builtins.genList (_: "x") payloadSize);
  sourceHeavy = d.report.fromList (
    builtins.genList (
      index:
      d.error {
        id = "source-${toString index}";
        code = "benchmark::source-heavy";
        message = "source-backed failure ${toString index}";
        labels = [
          (d.label.primary {
            source = d.source.inline {
              name = "generated-${toString index}.nix";
              content = "value-${toString index} = ${payload};\n";
            };
            span = d.span.point {
              line = 1;
              column = 1;
            };
            message = "generated declaration";
          })
        ];
      }
    ) size
  );

  report =
    if workload == "deep" then
      deep
    else if workload == "shared" then
      shared
    else if workload == "source-heavy" then
      sourceHeavy
    else
      wide;

  result =
    if phase == "construct" then
      report
    else if phase == "admit" then
      d.report.fromValue report
    else if phase == "validate" then
      d.report.validate report
    else if phase == "compact" then
      d.render.compact report
    else if phase == "graphical" then
      d.render.default report
    else if phase == "throw-render" then
      d.render.forThrow report
    else if phase == "guard" then
      d.guard {
        inherit report;
        emitWarnings = false;
        value = "ok\n";
      }
    else
      throw "unknown benchmark phase `${phase}`";
in
builtins.deepSeq result "ok\n"
