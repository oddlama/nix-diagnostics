{ diagnostics }:
let
  d = diagnostics;
  flags = report: {
    errors = d.report.hasErrors report;
    warnings = d.report.hasWarnings report;
  };
  error = d.error {
    id = "error";
    code = "test.must-block";
    message = "must block";
  };
  warnings = builtins.genList (
    i:
    d.warning {
      id = "w${toString i}";
      code = "test.warning";
      message = "warning";
      related = builtins.genList (_: "w0") 4096;
    }
  ) 8;
  rooted = d.report.fromList (warnings ++ [ error ]);
  denseIds = builtins.genList (i: "dense-${toString i}") 182;
  dense = d.report.fromList (
    (builtins.map (
      id:
      d.warning {
        inherit id;
        code = "test.dense";
        message = "dense related graph";
        related = denseIds;
      }
    ) denseIds)
    ++ [ error ]
  );
  hidden = d.report.make {
    diagnostics =
      (builtins.genList (
        i:
        d.warning {
          id = "w${toString i}";
          code = "test.warning";
          message = "warning";
          related = builtins.genList (
            j:
            if j == 0 && i < 7 then
              "w${toString (i + 1)}"
            else if i == 7 && j == 4095 then
              "error"
            else
              "w0"
          ) 4096;
        }
      ) 8)
      ++ [ error ];
    roots = builtins.genList (i: "w${toString i}") 8;
  };
  blocked =
    report:
    !(builtins.tryEval (
      d.guard {
        inherit report;
        emitWarnings = false;
        value = 42;
      }
    )).success;
  orphan = d.report.make {
    diagnostics = [
      (d.warning {
        id = "root";
        message = "small warning";
      })
      error
    ];
    roots = [ "root" ];
  };
  inspection = d.report.validate hidden;
  justWithin = d.report.fromList (
    builtins.map (
      warning:
      warning
      // {
        related = builtins.genList (_: "w0") 4095;
      }
    ) warnings
  );
  nativeWide = d.report.fromList (
    builtins.genList (
      i:
      d.warning {
        id = "wide-${toString i}";
        message = "wide native report";
      }
    ) (d.report.graphLimits.maxDiagnostics + 1)
  );
in
[
  {
    name = "root error severity survives exhausted repeated-edge traversal";
    ok =
      flags rooted == {
        errors = true;
        warnings = true;
      };
  }
  {
    name = "root error severity survives exhausted dense unique-edge traversal";
    ok =
      flags dense == {
        errors = true;
        warnings = true;
      };
  }
  {
    name = "exhausted rooted and dense reports never authorize guarded values";
    ok =
      blocked rooted
      && blocked dense
      && !(builtins.tryEval (
        d.guardOf {
          report = rooted;
          emitWarnings = false;
          value = 42;
        }
      )).success;
  }
  {
    name = "uninspected reachable errors yield unknown severity, not false absence";
    ok =
      flags hidden == {
        errors = null;
        warnings = true;
      };
  }
  {
    name = "partial severity buckets carry explicit completeness and retain known roots";
    ok =
      let
        severity = d.report.severityIds rooted;
      in
      !(severity.complete or true) && severity.error == [ "error" ];
  }
  {
    name = "exhausted exact-list queries return unknown rather than partial lists";
    ok =
      d.report.errors rooted == null
      && d.report.reachableIds hidden == null
      && d.report.rootIdsBySeverity "error" hidden == null;
  }
  {
    name = "truncated graph inspection does not mislabel unvisited nodes unreachable";
    ok = inspection.truncated && inspection.unreachable == null && blocked hidden;
  }
  {
    name = "unreachable errors remain inactive when reachability is complete";
    ok =
      flags orphan == {
        errors = false;
        warnings = true;
      }
      && d.report.errors orphan == [ ]
      && (d.report.validate orphan).unreachable == [ "error" ]
      &&
        d.guard {
          report = orphan;
          emitWarnings = false;
          value = 42;
        } == 42;
  }
  {
    name = "a graph-limit warning code cannot itself withhold guard authority";
    ok =
      d.guard {
        report = d.report.fromList [
          (d.warning {
            code = "diagnostics::graph-limit";
            message = "ordinary user warning";
          })
        ];
        emitWarnings = false;
        value = 42;
      } == 42;
  }
  {
    name = "wide repeated references just within the edge limit validate without native recursion";
    ok =
      (d.report.validate justWithin).ok
      &&
        flags justWithin == {
          errors = false;
          warnings = true;
        }
      &&
        d.guard {
          report = justWithin;
          emitWarnings = false;
          value = 42;
        } == 42;
  }
  {
    name = "native normalized reports also withhold output at the node limit";
    ok =
      (d.report.validateOf nativeWide).truncated
      && !(d.report.severityIdsOf nativeWide).complete
      && !(builtins.tryEval (
        d.guardOf {
          report = nativeWide;
          emitWarnings = false;
          value = 42;
        }
      )).success;
  }
  {
    name = "traversal preserves structural graph budgets";
    ok =
      d.report.graphLimits == {
        maxDiagnostics = 4096;
        maxEdges = 32768;
        maxDepth = 512;
        maxIssues = 512;
      };
  }
]
