{ diagnostics }:
let
  d = diagnostics;

  showcaseReport = import ../examples/showcase.nix { inherit diagnostics; };
  showcaseRendered = d.render.ansi showcaseReport;

  contains = needle: value: builtins.replaceStrings [ needle ] [ "" ] value != value;
  isPrintableAsciiText =
    value:
    builtins.all (line: builtins.match "[ -~]*" line != null) (
      builtins.filter builtins.isString (builtins.split "\n" value)
    );
  countMatches =
    pattern: value: builtins.length (builtins.filter builtins.isList (builtins.split pattern value));

  source = d.source.inline {
    name = "config.nix";
    language = "nix";
    content = "{\n  app = bad;\n}\n";
  };

  ambiguous =
    d.error {
      code = "provider.ambiguous";
      message = "multiple providers match executor";
    }
    |> d.diagnostic.withLabel (
      d.label.primary {
        inherit source;
        span = d.span.range {
          start = {
            line = 2;
            column = 3;
          };
          end = {
            line = 2;
            column = 6;
          };
        };
        message = "requires exactly one executor";
      }
    )
    |> d.diagnostic.withHelp "bind one explicitly";

  ambiguousReport = d.report.fromList [ ambiguous ];
  ambiguousJSON = d.report.toJSON ambiguousReport;
  admittedJSONReport = d.report.fromJSON ambiguousJSON;

  expectedDefault = builtins.concatStringsSep "\n" [
    "error[provider.ambiguous]: multiple providers match executor"
    "  ╭─▶ config.nix:2:3"
    "  │"
    "1 │ {"
    "2 │   app = bad;"
    "  ·   ─── requires exactly one executor"
    "3 │ }"
    "  ╰────"
    "  = help: bind one explicitly"
  ];

  emptyReport = d.report.fromList [ ];
  lazyChecked = d.guard {
    report = emptyReport;
    value = {
      marker = true;
      untouched = throw "must not force";
    };
  };

  throwingGuard = builtins.tryEval (
    d.guard {
      report = ambiguousReport;
      value = 42;
    }
  );

  warningReport = d.report.fromList [
    (d.warning {
      code = "test.warning";
      message = "careful";
    })
  ];

  longCodeDiagnostic = d.error {
    code = builtins.concatStringsSep "" (builtins.genList (_: "c") 300);
    message = "long code";
  };
  longUnicodeCodeDiagnostic = d.error {
    code = builtins.concatStringsSep "" (builtins.genList (_: "é") 300);
    message = "long non-ASCII code";
  };

  adviceOnlyReport = d.report.fromList [
    (d.advice {
      code = "test.advice";
      message = "for your information";
    })
  ];

  firstSource = d.source.inline {
    name = "first.nix";
    content = "first = bad;\n";
  };
  secondSource = d.source.inline {
    name = "second.nix";
    content = "second = bad;\n";
  };
  multiSourceReport = d.report.fromList [
    (
      d.error {
        code = "test.conflict";
        message = "definitions conflict";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = firstSource;
          span = d.span.point {
            line = 1;
            column = 1;
          };
          message = "first definition";
        }
      )
      |> d.diagnostic.withLabel (
        d.label.secondary {
          source = secondSource;
          span = d.span.point {
            line = 1;
            column = 1;
          };
          message = "second definition";
        }
      )
    )
  ];
  multiSourceRendered = d.render.ascii multiSourceReport;

  positioned = import ./fixtures/diagnostic-position.nix;
  positionLabel = d.label.atAttr {
    attr = "broken";
    attrs = positioned;
    message = "declared here";
  };
  unavailablePositionLabel = d.label.atAttr {
    attr = "absent";
    attrs = positioned;
  };
  nullLabelDiagnostic = d.diagnostic.withLabel unavailablePositionLabel (
    d.error {
      code = "test.null-label";
      message = "position is optional";
    }
  );
  normalizedCombinatorDiagnostic =
    d.error {
      code = "test.normalized-combinator";
      message = "combinators stay normalized";
    }
    |> d.diagnostic.withHelp (_: true)
    |> d.diagnostic.withCauseId "";
  positionedReport = d.report.fromList [
    (
      d.error {
        code = "test.position";
        message = "position captured";
      }
      |> d.diagnostic.withLabel positionLabel
    )
  ];
  positionedRender = d.render.custom {
    sourceLoading = "declared-files";
  } positionedReport;

  policyFileSource = d.source.file {
    path = ./fixtures/diagnostic-position.nix;
    name = "policy-file.nix";
  };
  policyFileReport = d.report.fromList [
    (
      d.error {
        code = "test.source-policy";
        message = "source loading policy";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = policyFileSource;
          span = d.span.point {
            line = 3;
            column = 3;
          };
          message = "file label";
        }
      )
    )
  ];
  defaultFileRendered = d.render.default (d.report.fromValue policyFileReport);
  declaredFileRendered = d.render.custom {
    sourceLoading = "declared-files";
  } (d.report.fromValue policyFileReport);
  trustedFileProfileRendered = d.render.files (d.report.fromValue policyFileReport);
  unrecognizedLoadingRendered = d.render.custom {
    sourceLoading = "off";
  } (d.report.fromValue policyFileReport);
  guardedFileReport = builtins.tryEval (
    d.guard {
      report = policyFileReport;
      renderOptions.sourceLoading = "declared-files";
      value = true;
    }
  );

  staleSource = d.source.inline {
    name = "stale.nix";
    content = "staleContent = true;\n";
    hash = builtins.hashString "sha256" "different content";
  };
  staleSourceReport = d.report.fromList [
    (
      d.error {
        code = "test.stale-source";
        message = "stale source";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = staleSource;
          span = d.span.point {
            line = 1;
            column = 1;
          };
        }
      )
    )
  ];
  staleSourceRendered = d.render.default staleSourceReport;

  missingSource = d.source.file {
    path = "${./fixtures}/definitely-missing.nix";
    name = "missing.nix";
  };
  missingSourceReport = d.report.fromList [
    (
      d.error {
        code = "test.missing-source";
        message = "missing source";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = missingSource;
          span = d.span.point {
            line = 2;
            column = 1;
          };
        }
      )
    )
  ];
  unusablePathReport =
    path:
    d.report.fromList [
      (
        d.error {
          code = "test.unusable-path";
          message = "unusable declared path";
        }
        |> d.diagnostic.withLabel (
          d.label.primary {
            source = d.source.file {
              inherit path;
              name = "unusable.nix";
            };
            span = d.span.point {
              line = 1;
              column = 1;
            };
          }
        )
      )
    ];
  relativePathRendered = d.render.files (unusablePathReport "relative/unusable.nix");
  emptyPathRendered = d.render.files (unusablePathReport "");
  directoryPathRendered = d.render.files (unusablePathReport (toString ./fixtures));
  defaultPathRendered = d.render.files (
    d.report.fromList [
      (
        d.error {
          code = "test.default-path";
          message = "default declared path";
        }
        |> d.diagnostic.withLabel (
          d.label.primary {
            source = d.source.file { };
            span = d.span.point {
              line = 1;
              column = 1;
            };
          }
        )
      )
    ]
  );

  missingSourceRendered = d.render.custom {
    sourceLoading = "declared-files";
  } missingSourceReport;

  outOfBoundsReport = d.report.fromList [
    (
      d.error {
        code = "test.out-of-bounds";
        message = "out of bounds";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = firstSource;
          span = d.span.point {
            line = 99;
            column = 1;
          };
        }
      )
    )
  ];
  outOfBoundsColumnReport = d.report.fromList [
    (d.error {
      code = "test.out-of-bounds-column";
      message = "column out of bounds";
      labels = [
        (d.label.primary {
          source = firstSource;
          span = d.span.range {
            start = {
              line = 1;
              column = 99;
            };
            end = {
              line = 1;
              column = 120;
            };
          };
        })
      ];
    })
  ];
  outOfBoundsByteEndReport = d.report.fromList [
    (d.error {
      code = "test.out-of-bounds-byte-end";
      message = "byte end out of bounds";
      labels = [
        (d.label.primary {
          source = firstSource;
          span = d.span.bytes {
            offset = 1;
            length = 1000;
          };
        })
      ];
    })
  ];
  endOfLinePointReport = d.report.fromList [
    (d.error {
      code = "test.end-of-line-point";
      message = "end of line point";
      labels = [
        (d.label.primary {
          source = firstSource;
          span = d.span.point {
            line = 1;
            column = 13;
          };
        })
      ];
    })
  ];

  cause =
    d.error {
      code = "test.root";
      message = "root cause";
    }
    |> d.diagnostic.identify "root-cause";
  blocked =
    d.error {
      code = "test.blocked";
      message = "dependent computation blocked";
      causes = [ "root-cause" ];
    }
    |> d.diagnostic.identify "blocked";
  causalReport = d.report.make {
    diagnostics = [
      cause
      blocked
    ];
    roots = [ "blocked" ];
  };

  orphanReport = d.report.make {
    diagnostics = [
      (d.warning {
        id = "visible";
        code = "test.visible";
        message = "visible warning";
      })
      (d.error {
        id = "orphan";
        code = "test.orphan";
        message = "unreachable error";
      })
    ];
    roots = [ "visible" ];
  };
  orphanGuard = builtins.tryEval (
    d.guard {
      report = orphanReport;
      emitWarnings = false;
      value = true;
    }
  );
  orphanInspection = d.report.validate orphanReport;

  nestedErrorReport = d.report.make {
    diagnostics = [
      (d.warning {
        id = "operation";
        code = "test.operation";
        message = "operation could not finish";
        causes = [ "failure" ];
      })
      (d.error {
        id = "failure";
        code = "test.failure";
        message = "underlying failure";
      })
    ];
    roots = [ "operation" ];
  };
  nestedErrorRendered = d.render.forThrow nestedErrorReport;

  fallback = d.render.safe (_: throw "broken renderer") ambiguousReport;

  sensitiveSource = d.source.inline {
    name = "secrets.nix";
    snippets = "location-only";
    content = "password = TOPSECRET;\n";
  };
  sensitiveReport = d.report.fromList [
    (
      d.error {
        code = "test.sensitive";
        message = "secret is invalid";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = sensitiveSource;
          span = d.span.point {
            line = 1;
            column = 12;
          };
          message = "sensitive field";
        }
      )
    )
  ];
  sensitiveRendered = d.render.default sensitiveReport;

  byteSource = d.source.inline {
    name = "bytes.txt";
    content = "abc\nxyz\n";
  };
  hiddenByteSource = d.source.inline {
    name = "hidden.bin";
    snippets = "location-only";
    content = "abcdef";
  };
  byteReport = d.report.fromList [
    (
      d.error {
        code = "test.bytes";
        message = "byte span";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = byteSource;
          span = d.span.bytes {
            offset = 4;
            length = 3;
          };
          message = "xyz";
        }
      )
    )
  ];

  hiddenByteReport = d.report.fromList [
    (
      d.error {
        code = "test.hidden-bytes";
        message = "hidden byte span";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = hiddenByteSource;
          span = d.span.bytes {
            offset = 2;
            length = 3;
          };
        }
      )
    )
  ];

  tabSource = d.source.inline {
    name = "tabs.nix";
    content = "x\tbad = true;\n";
  };
  tabReport = d.report.fromList [
    (
      d.error {
        code = "test.tabs";
        message = "tab alignment";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = tabSource;
          span = d.span.point {
            line = 1;
            column = 3;
          };
          message = "aligned";
        }
      )
    )
  ];

  windowSource = d.source.inline {
    name = "window.txt";
    content = builtins.concatStringsSep "\n" (
      builtins.genList (index: "line ${toString (index + 1)}") 20
    );
  };
  windowReport = d.report.fromList [
    (
      d.error {
        code = "test.window";
        message = "window clipping";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = windowSource;
          span = d.span.point {
            line = 10;
            column = 1;
          };
          message = "target";
        }
      )
    )
  ];
  tightWindowRendered = d.render.custom {
    contextLines = 8;
    maxSourceLines = 3;
  } windowReport;

  longLineSource = d.source.inline {
    name = "long.txt";
    content = builtins.concatStringsSep "" (builtins.genList (_: "x") 1000);
  };
  longLineReport = d.report.fromList [
    (
      d.error {
        code = "test.long-line";
        message = "long line";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = longLineSource;
          span = d.span.point {
            line = 1;
            column = 900;
          };
          message = "target";
        }
      )
    )
  ];
  longLineRendered = d.render.custom { maxLineBytes = 40; } longLineReport;
  narrowWidthRendered = d.render.custom { width = 40; } longLineReport;

  overlappingSource = d.source.inline {
    name = "overlap.nix";
    content = ''
      service = {
        executor = badProvider;
        target = "production";
      };
    '';
  };
  overlappingReport = d.report.fromList [
    (d.error {
      code = "test.overlapping-labels";
      message = "several declarations overlap";
      labels = [
        (d.label.primary {
          source = overlappingSource;
          span = d.span.range {
            start = {
              line = 2;
              column = 3;
            };
            end = {
              line = 2;
              column = 18;
            };
          };
          message = "complete assignment";
        })
        (d.label.secondary {
          source = overlappingSource;
          span = d.span.range {
            start = {
              line = 2;
              column = 14;
            };
            end = {
              line = 2;
              column = 25;
            };
          };
          message = "invalid provider";
        })
        (d.label.secondary {
          source = overlappingSource;
          span = d.span.range {
            start = {
              line = 3;
              column = 12;
            };
            end = {
              line = 3;
              column = 24;
            };
          };
          message = "affected target";
        })
      ];
    })
  ];
  overlappingRendered = d.render.default overlappingReport;

  multilineSource = d.source.inline {
    name = "multiline.nix";
    content = ''
      alpha = true;
      block = {
        one = 1;
        two = 2;
      };
      omega = true;
    '';
  };
  multilineReport = d.report.fromList [
    (d.error {
      code = "test.multiline-label";
      message = "a complete block is invalid";
      labels = [
        (d.label.primary {
          source = multilineSource;
          span = d.span.range {
            start = {
              line = 2;
              column = 1;
            };
            end = {
              line = 6;
              column = 1;
            };
          };
          message = "invalid block";
        })
      ];
    })
  ];
  multilineRendered = d.render.default multilineReport;
  multilineAsciiRendered = d.render.ascii multilineReport;

  longMultilineSource = d.source.inline {
    name = "long-multiline.txt";
    content = builtins.concatStringsSep "\n" (
      builtins.genList (index: "row ${toString (index + 1)}") 40
    );
  };
  longMultilineReport = d.report.fromList [
    (d.error {
      code = "test.long-multiline";
      message = "a long range is invalid";
      labels = [
        (d.label.primary {
          source = longMultilineSource;
          span = d.span.range {
            start = {
              line = 2;
              column = 1;
            };
            end = {
              line = 40;
              column = 1;
            };
          };
          message = "long range";
        })
      ];
    })
  ];
  longMultilineRendered = d.render.custom {
    contextLines = 10;
    maxSourceLines = 4;
  } longMultilineReport;

  ansiRendered = d.render.ansi ambiguousReport;
  invalidColorRendered = d.render.custom { color = "sparkles"; } ambiguousReport;

  boundedCollectionsReport = d.report.fromList [
    (d.error {
      code = "test.bounded-collections";
      message = "bounded collections";
      notes = builtins.genList (index: "note ${toString index}") 5;
    })
  ];
  boundedCollectionsRendered = d.render.custom {
    maxNotesPerDiagnostic = 2;
  } boundedCollectionsReport;

  hugeText = builtins.concatStringsSep "" (builtins.genList (_: "y") 10000);
  hugeTextReport = d.report.fromList [
    (
      d.error {
        code = "test.huge-text";
        message = hugeText;
        notes = [ hugeText ];
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = firstSource;
          span = d.span.point {
            line = 1;
            column = 1;
          };
          message = hugeText;
        }
      )
    )
  ];
  hugeTextRendered = d.render.custom { maxTextBytes = 64; } hugeTextReport;
  unicodeBoundaryMessage = builtins.concatStringsSep "" (builtins.genList (_: "a") 28) + "ézzzz";
  unicodeBoundaryRendered = d.render.custom { maxTextBytes = 32; } (
    d.report.fromList [
      (d.error {
        code = "test.unicode-boundary";
        message = unicodeBoundaryMessage;
      })
    ]
  );
  escapeCharacter = builtins.fromJSON ''"\u001b"'';
  hostileTextRendered = d.render.default (
    d.report.fromList [
      (d.error {
        code = "test.hostile-text";
        message = "first line\nsecond line${escapeCharacter}[31m";
        labels = [
          (d.label.primary {
            source = d.source.inline {
              name = "hostile${escapeCharacter}source.nix";
              content = "value = ${escapeCharacter}[31mred;\n";
            };
            span = d.span.point {
              line = 1;
              column = 1;
            };
            message = "label\ncontinuation";
          })
        ];
      })
    ]
  );
  oversizedUnicodeLineRendered = d.render.custom { maxLineBytes = 32; } (
    d.report.fromList [
      (d.error {
        code = "test.oversized-unicode-line";
        message = "oversized Unicode source";
        labels = [
          (d.label.primary {
            source = d.source.inline {
              name = "unicode-long.nix";
              content = builtins.concatStringsSep "" (builtins.genList (_: "é") 100) + "\n";
            };
            span = d.span.point {
              line = 1;
              column = 1;
            };
          })
        ];
      })
    ]
  );

  renderBudgetReport = d.report.make {
    diagnostics = [
      (d.error {
        id = "budget-root";
        code = "test.budget-root";
        message = "budget root";
        causes = builtins.genList (index: "budget-${toString index}") 5;
      })
    ]
    ++ builtins.genList (
      index:
      d.error {
        id = "budget-${toString index}";
        code = "test.budget-child";
        message = "budget child ${toString index}";
      }
    ) 5;
    roots = [ "budget-root" ];
  };
  renderBudgetOutput = d.render.custom {
    maxRenderedDiagnostics = 3;
    maxRelationsPerDiagnostic = 10;
  } renderBudgetReport;
  outputByteBudgetRendered =
    d.render.custom
      {
        maxOutputBytes = 1024;
      }
      (
        d.report.fromList [
          (d.error {
            code = "test.output-byte-budget";
            message = "output byte budget";
            help = builtins.genList (_: hugeText) 10;
          })
        ]
      );
  wideErrorReport = d.report.fromList (
    builtins.genList (
      index:
      d.error {
        code = "test.wide-${toString index}";
        message = "a fairly long diagnostic message number ${toString index}";
      }
    ) 200
  );

  malformedReport = {
    format = "nix-diagnostics";
    version = 1;
    sources = { };
    diagnostics.bad = _: "not a diagnostic";
    roots = [ "bad" ];
  };
  unsupportedVersionWire = {
    format = "nix-diagnostics";
    version = 99;
    sources = { };
    diagnostics = { };
    roots = [ ];
  };
  unsupportedVersionReport = d.report.fromValue unsupportedVersionWire;
  admissionLimitedReport = d.report.fromValue {
    format = "nix-diagnostics";
    version = 1;
    sources = { };
    diagnostics.problem = {
      severity = "error";
      code = "test.admission-limit";
      message = "too many labels";
      labels = builtins.genList (_: {
        source = "missing";
        span = d.span.point { };
      }) (d.report.admissionLimits.maxLabelsPerDiagnostic + 1);
    };
    roots = [ "problem" ];
  };
  thrownTopLevelWire = builtins.tryEval (
    builtins.toJSON (
      d.report.fromValue {
        format = "nix-diagnostics";
        version = 1;
        sources = throw "source registry failed";
        diagnostics = { };
        roots = [ ];
      }
    )
  );
  wideExtensionReport = d.report.fromList [
    (d.error {
      code = "test.wide-extension";
      message = "wide extension";
      data = builtins.listToAttrs (
        builtins.genList (index: {
          name = "entry-${toString index}";
          value = index;
        }) (d.report.extensionLimits.maxCollection + 1)
      );
    })
  ];

  cyclic =
    d.error {
      code = "test.cycle";
      message = "cycle";
      causes = [ "cycle" ];
    }
    |> d.diagnostic.identify "cycle";
  cyclicReport = d.report.make {
    diagnostics = [ cyclic ];
    roots = [ "cycle" ];
  };
  cyclicInspection = d.report.validate cyclicReport;

  danglingReport = d.report.fromList [
    (d.error {
      id = "dangling";
      code = "test.dangling";
      message = "missing dependency";
      causes = [ "absent" ];
    })
  ];
  danglingInspection = d.report.validate danglingReport;
  danglingValidated = d.report.withValidation danglingReport;

  deepGraphReport = d.report.make {
    diagnostics = builtins.genList (
      index:
      d.error {
        id = "deep-${toString index}";
        code = "test.deep";
        message = "deep diagnostic ${toString index}";
        causes =
          if index + 1 < d.report.graphLimits.maxDepth + 2 then [ "deep-${toString (index + 1)}" ] else [ ];
      }
    ) (d.report.graphLimits.maxDepth + 2);
    roots = [ "deep-0" ];
  };
  deepGraphInspection = d.report.validate deepGraphReport;
  deepWarningGraphReport = d.report.make {
    diagnostics = builtins.genList (
      index:
      d.warning {
        id = "deep-warning-${toString index}";
        code = "test.deep-warning";
        message = "deep warning ${toString index}";
        causes =
          if index + 1 < d.report.graphLimits.maxDepth + 2 then
            [ "deep-warning-${toString (index + 1)}" ]
          else
            [ ];
      }
    ) (d.report.graphLimits.maxDepth + 2);
    roots = [ "deep-warning-0" ];
  };
  deepWarningGuarded = builtins.tryEval (
    d.guard {
      report = deepWarningGraphReport;
      emitWarnings = false;
      value = "payload";
    }
  );

  danglingWarningReport = d.report.fromList [
    (d.warning {
      id = "dangling-warning";
      code = "test.dangling-warning";
      message = "warning with missing cause";
      causes = [ "absent" ];
    })
  ];
  danglingWarningGuard = builtins.tryEval (
    d.guard {
      report = danglingWarningReport;
      value = true;
    }
  );
  graphBypassAttempt = builtins.tryEval (
    d.guard {
      report = danglingWarningReport;
      validateGraph = false;
      value = true;
    }
  );

  collidingReport =
    sourceName: sourceText: message:
    let
      localSource = d.source.inline {
        id = "shared-source";
        name = sourceName;
        content = "${sourceText} = bad;\n";
      };
      localDiagnostic =
        d.error {
          id = "shared-diagnostic";
          code = "test.collision";
          inherit message;
          context = [
            {
              source = "shared-source";
              message = "while checking this definition";
            }
          ];
          suggestions = [
            {
              message = "replace the definition";
              edits = [
                {
                  source = "shared-source";
                  span = d.span.point {
                    line = 1;
                    column = 1;
                  };
                  replacement = "fixed";
                }
              ];
            }
          ];
        }
        |> d.diagnostic.withLabel (
          d.label.primary {
            source = localSource;
            span = d.span.point {
              line = 1;
              column = 1;
            };
            message = "defined here";
          }
        );
    in
    d.report.fromList [ localDiagnostic ];

  firstCollidingReport = collidingReport "first.nix" "firstValue" "first definition";
  maximumId = builtins.concatStringsSep "" (builtins.genList (_: "a") 256);
  maximumIdCombined = d.report.combine [
    (d.report.fromList [
      (d.error {
        id = maximumId;
        code = "test.maximum-id-first";
        message = "first maximum ID";
      })
    ])
    (d.report.fromList [
      (d.error {
        id = maximumId;
        code = "test.maximum-id-second";
        message = "second maximum ID";
      })
    ])
  ];
  invalidWithRoots = d.report.withRoots [ "" ] firstCollidingReport;
  invalidWithRootsGuard = builtins.tryEval (
    d.guard {
      report = invalidWithRoots;
      value = true;
    }
  );
  oversizedSourceKey = builtins.concatStringsSep "" (builtins.genList (_: "s") 300);
  normalizedSourceKeyReport = d.report.make {
    diagnostics = [
      (d.warning {
        code = "test.source-key";
        message = "source key normalization";
      })
    ];
    sources.${oversizedSourceKey} = {
      name = "oversized source key";
      snippets = "location-only";
    };
  };
  danglingSourceInspection = d.report.validate (firstCollidingReport // { sources = { }; });
  secondCollidingReport = collidingReport "second.nix" "secondValue" "second definition";
  collisionCombined = d.report.combine [
    firstCollidingReport
    secondCollidingReport
  ];
  collisionRendered = d.render.default collisionCombined;
  secondCollisionId = builtins.elemAt collisionCombined.roots 1;
  secondCollision = collisionCombined.diagnostics.${secondCollisionId};
  secondCollisionSource = (builtins.head secondCollision.labels).source;
  compatibleCombined = d.report.combine [
    firstCollidingReport
    firstCollidingReport
  ];

  duplicateDiagnosticReport = d.report.fromList [
    (d.warning {
      id = "duplicate";
      code = "test.duplicate-first";
      message = "first definition";
    })
    (d.warning {
      id = "duplicate";
      code = "test.duplicate-second";
      message = "second definition";
    })
  ];
  duplicateDiagnosticRendered = d.render.compact duplicateDiagnosticReport;

  duplicateSourceOne = d.source.inline {
    id = "duplicate-source";
    name = "first-source.nix";
    content = "first secret-ish content\n";
  };
  duplicateSourceTwo = d.source.inline {
    id = "duplicate-source";
    name = "second-source.nix";
    content = "second secret-ish content\n";
  };
  duplicateSourceReport = d.report.fromList [
    (
      d.warning {
        id = "source-user-one";
        code = "test.source-one";
        message = "first source user";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = duplicateSourceOne;
          span = d.span.point {
            line = 1;
            column = 1;
          };
        }
      )
    )
    (
      d.warning {
        id = "source-user-two";
        code = "test.source-two";
        message = "second source user";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = duplicateSourceTwo;
          span = d.span.point {
            line = 1;
            column = 1;
          };
        }
      )
    )
  ];
  duplicateSourceRendered = d.render.default duplicateSourceReport;

  forgedSourceReport = d.report.fromList [
    (
      d.error {
        code = "test.forged-source";
        message = "forged source marker";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = {
            __nixDiagnosticsSource = true;
            id = "forged";
            name = "forged.nix";
            content = _: "not JSON";
            origin.callback = _: true;
          };
          span = d.span.point {
            line = 1;
            column = 1;
          };
        }
      )
    )
  ];

  collidingGraphReport =
    suffix:
    d.report.make {
      diagnostics = [
        (d.error {
          id = "cause";
          code = "test.graph-cause";
          message = "${suffix} cause";
        })
        (d.error {
          id = "root";
          code = "test.graph-root";
          message = "${suffix} root";
          causes = [ "cause" ];
        })
      ];
      roots = [ "root" ];
    };
  collidingGraphCombined = d.report.combine [
    (collidingGraphReport "first")
    (collidingGraphReport "second")
  ];
  rewrittenRootId = builtins.elemAt collidingGraphCombined.roots 1;
  rewrittenRoot = collidingGraphCombined.diagnostics.${rewrittenRootId};
  rewrittenCauseId = builtins.head rewrittenRoot.causes;

  # The roots are byte-identical and only their causes differ, so comparing the
  # roots before their cause references are rewritten would merge them and
  # silently orphan the second cause.
  sharedRootReport =
    suffix:
    d.report.make {
      diagnostics = [
        (d.error {
          id = "cause";
          code = "test.shared-cause";
          message = "${suffix} underlying failure";
        })
        (d.error {
          id = "root";
          code = "test.shared-root";
          message = "identical root message";
          causes = [ "cause" ];
        })
      ];
      roots = [ "root" ];
    };
  sharedRootCombined = d.report.combine [
    (sharedRootReport "first")
    (sharedRootReport "second")
  ];
  sharedRootRendered = d.render.default sharedRootCombined;
  sharedRootReachable = d.report.reachableIds sharedRootCombined;

  relatedA = d.error {
    id = "related-a";
    code = "test.related";
    message = "related A";
    related = [ "related-b" ];
  };
  relatedB = d.error {
    id = "related-b";
    code = "test.related";
    message = "related B";
    related = [ "related-a" ];
  };
  relatedCycleInspection = d.report.validate (
    d.report.make {
      diagnostics = [
        relatedA
        relatedB
      ];
      roots = [ "related-a" ];
    }
  );

  partiallyBrokenLabelsReport = ambiguousReport // {
    diagnostics."diagnostic-0" = ambiguousReport.diagnostics."diagnostic-0" // {
      labels = ambiguousReport.diagnostics."diagnostic-0".labels ++ [
        {
          source = throw "broken label source";
          primary = false;
          span = d.span.point {
            line = 1;
            column = 1;
          };
          message = "unreachable";
        }
      ];
    };
  };
  partiallyBrokenLabelsRendered = d.render.safeDefault partiallyBrokenLabelsReport;

  crlfSource = d.source.inline {
    name = "crlf.txt";
    content = "a\r\nbc\r\n";
  };
  crlfReport = d.report.fromList [
    (
      d.error {
        code = "test.crlf";
        message = "CRLF byte span";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = crlfSource;
          span = d.span.bytes {
            offset = 3;
            length = 2;
          };
          message = "second line";
        }
      )
    )
  ];

  trailingNewlineSource = d.source.inline {
    name = "trailing.nix";
    content = "one\ntwo\n";
  };
  trailingNewlineReport = d.report.fromList [
    (
      d.error {
        code = "test.trailing-newline";
        message = "trailing newline";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = trailingNewlineSource;
          span = d.span.point {
            line = 2;
            column = 1;
          };
          message = "last line";
        }
      )
    )
  ];
  trailingNewlineRendered = d.render.default trailingNewlineReport;
  wholeFileSpanRendered = d.render.default (
    d.report.fromList [
      (
        d.error {
          code = "test.whole-file";
          message = "whole file span";
        }
        |> d.diagnostic.withLabel (
          d.label.primary {
            source = trailingNewlineSource;
            span = d.span.bytes {
              offset = 0;
              length = 8;
            };
            message = "everything";
          }
        )
      )
    ]
  );
  renderedRows = value: builtins.filter builtins.isString (builtins.split "\n" value);

  # Two labels start on the same long line, so a merged layout may only be used
  # when neither marker's view of that line is clipped differently.
  sameLineClipSource = d.source.inline {
    name = "clip.nix";
    content = "alpha = ${builtins.concatStringsSep "" (builtins.genList (_: "x") 200)} omega;\n";
  };
  sameLineClipReport = d.report.fromList [
    (
      d.error {
        code = "test.same-line-clip";
        message = "two labels on one long line";
      }
      |> d.diagnostic.withLabel (
        d.label.primary {
          source = sameLineClipSource;
          span = d.span.range {
            start = {
              line = 1;
              column = 1;
            };
            end = {
              line = 1;
              column = 6;
            };
          };
          message = "start";
        }
      )
      |> d.diagnostic.withLabel (
        d.label.secondary {
          source = sameLineClipSource;
          span = d.span.range {
            start = {
              line = 1;
              column = 210;
            };
            end = {
              line = 1;
              column = 215;
            };
          };
          message = "end";
        }
      )
    )
  ];
  sameLineClipRendered = d.render.default sameLineClipReport;
  narrowLineBytesRendered = d.render.custom { maxLineBytes = 24; } sameLineClipReport;

  structuredSuggestion = d.suggestion.make {
    message = "replace it";
    applicability = "definitely";
    edits = [
      {
        source = firstSource;
        span = d.span.range {
          start = {
            line = 1;
            column = 1;
          };
          end = {
            line = 1;
            column = 2;
          };
        };
        replacement = "fixed";
        expectedHash = builtins.hashString "sha256" "first = bad;\n";
      }
      (_: true)
    ];
  };
  unsafeMachineSuggestion = d.suggestion.make {
    message = "unsafe machine edit";
    applicability = "machine";
    edits = [
      {
        source = firstSource;
        span = d.span.point {
          line = 1;
          column = 1;
        };
        replacement = "fixed";
      }
    ];
  };
  emptyMachineSuggestion = d.suggestion.make {
    message = "empty machine edit";
    applicability = "machine";
    edits = [ ];
  };
  structuredSuggestionReport = d.report.fromList [
    (d.error {
      code = "test.suggestion";
      message = "structured suggestion";
      suggestions = [ structuredSuggestion ];
    })
  ];
  structuredSuggestionRendered = d.render.default structuredSuggestionReport;
  compactSuggestionRendered = d.render.compact structuredSuggestionReport;

  sensitiveEditReport = d.report.fromList [
    (d.error {
      code = "test.sensitive-edit";
      message = "sensitive suggestion edit";
      suggestions = [
        (d.suggestion.make {
          message = "rewrite the secret";
          edits = [
            (d.suggestion.edit {
              source = d.source.file {
                path = ./fixtures/diagnostic-position.nix;
                name = "sensitive-edit.nix";
                snippets = "location-only";
              };
              span = d.span.bytes {
                offset = 4;
                length = 6;
              };
              replacement = "redacted";
            })
          ];
        })
      ];
    })
  ];
  sensitiveEditRendered = d.render.files sensitiveEditReport;

  staleEditReport = d.report.fromList [
    (d.error {
      code = "test.stale-edit";
      message = "stale suggestion edit";
      suggestions = [
        (d.suggestion.make {
          message = "rewrite outdated content";
          edits = [
            (d.suggestion.edit {
              source = firstSource;
              span = d.span.bytes {
                offset = 0;
                length = 5;
              };
              replacement = "fixed";
              expectedHash = builtins.hashString "sha256" "different content";
            })
          ];
        })
      ];
    })
  ];
  staleEditRendered = d.render.default staleEditReport;
  manySuggestionEditsReport = d.report.fromList [
    (d.error {
      code = "test.many-suggestion-edits";
      message = "many edits";
      suggestions = [
        (d.suggestion.make {
          message = "replace several values";
          edits = builtins.genList (
            index:
            d.suggestion.edit {
              source = firstSource;
              span = d.span.point {
                line = 1;
                column = index + 1;
              };
              replacement = toString index;
            }
          ) 5;
        })
      ];
    })
  ];
  boundedSuggestionEditsRendered = d.render.custom {
    maxSuggestionEditsPerSuggestion = 2;
  } manySuggestionEditsReport;
  explicitSourceIdReport = d.report.make {
    sources = [ firstSource ];
    diagnostics = [
      (d.error {
        code = "test.explicit-source-id";
        message = "label uses an explicit source ID";
        labels = [
          (d.label.primary {
            source = firstSource.id;
            span = d.span.point {
              line = 1;
              column = 1;
            };
          })
        ];
      })
    ];
  };
  structuredContextReport = d.report.fromList [
    (d.error {
      code = "test.structured-context";
      message = "structured context";
      context = [
        (d.context.make {
          message = "while reading the first definition";
          source = firstSource;
          span = d.span.point {
            line = 1;
            column = 1;
          };
          data.operation = "read";
        })
        (d.context.make {
          message = "from a labeled context";
          label = d.label.secondary {
            source = secondSource;
            span = d.span.point {
              line = 1;
              column = 1;
            };
          };
        })
      ];
    })
  ];

  structuredContextRendered = d.render.default structuredContextReport;
  locationOnlyContextReport = d.report.fromList [
    (d.error {
      code = "test.location-context";
      message = "context without a message";
      context = [
        (d.context.make {
          source = firstSource;
          span = d.span.point {
            line = 1;
            column = 3;
          };
        })
        "a plain string frame"
        (d.context.make { operation = "opaque producer data"; })
      ];
    })
  ];
  locationOnlyContextRendered = d.render.default locationOnlyContextReport;

  malformedConstructorValues = [
    (d.error (_: true))
    (d.label.primary (_: true))
    (d.span.point (_: true))
    (d.span.range (_: true))
    (d.span.bytes (_: true))
    (d.source.make (_: true))
    (d.source.file (_: true))
    (d.source.inline (_: true))
    (d.source.generated (_: true))
    (d.report.make (_: true))
  ];

  unsafePayloadReport = d.report.fromList [
    (d.error {
      code = "test.unsafe-data";
      message = "unsafe extension data";
      data.callback = _: true;
      suggestions = [ (_: true) ];
    })
  ];
  thrownFieldsReport = d.report.fromList [
    (d.error {
      code = "test.thrown-fields";
      message = throw "message thunk";
      data = throw "data thunk";
      suggestions = throw "suggestions thunk";
      context = throw "context thunk";
    })
  ];
in
[
  {
    name = "diagnostic schema is independently versioned";
    ok =
      d.schema == {
        format = "nix-diagnostics";
        version = 1;
      };
  }
  {
    name = "showcase exercises diverse colored diagnostics";
    ok =
      builtins.length showcaseReport.roots == 4
      && builtins.length (builtins.attrNames showcaseReport.sources) == 3
      && contains "showcase::provider::ambiguous" showcaseRendered
      && contains "caused by:" showcaseRendered
      && contains escapeCharacter showcaseRendered;
  }
  {
    name = "normalized report is JSON serializable";
    ok = builtins.isString (builtins.toJSON ambiguousReport);
  }
  {
    name = "default renderer produces deterministic source output";
    ok = d.render.default ambiguousReport == expectedDefault;
  }
  {
    name = "throw renderer omits redundant top-level severity";
    ok = builtins.substring 0 1 (d.render.forThrow ambiguousReport) == "[";
  }
  {
    name = "error guard throws";
    ok = !throwingGuard.success;
  }
  {
    name = "successful guard preserves payload laziness";
    ok = lazyChecked.marker;
  }
  {
    name = "severity-targeted rendering falls back to the report roots";
    ok =
      d.report.rootIdsBySeverity "error" warningReport == [ ]
      && contains "[test.warning] careful" (d.render.forThrow warningReport)
      && contains "[provider.ambiguous]" (d.render.forWarning { } ambiguousReport);
  }
  {
    name = "warning rendering is available without throwing";
    ok = d.render.forWarning { } warningReport == "[test.warning] careful";
  }
  {
    name = "one diagnostic can render labels from several sources";
    ok = contains "first.nix" multiSourceRendered && contains "second.nix" multiSourceRendered;
  }
  {
    name = "unsafeGetAttrPos source can be rendered directly";
    ok = positionLabel != null && contains "broken = 123;" positionedRender;
  }
  {
    name = "optional attr positions compose without synthetic labels";
    ok =
      unavailablePositionLabel == null
      && nullLabelDiagnostic.labels == [ ]
      && builtins.isString (builtins.toJSON normalizedCombinatorDiagnostic)
      && normalizedCombinatorDiagnostic.help == [ ]
      && normalizedCombinatorDiagnostic.causes == [ ];
  }
  {
    name = "default rendering never reads paths from foreign reports";
    ok =
      contains "file source loading disabled" defaultFileRendered
      && !contains "broken = 123;" defaultFileRendered;
  }
  {
    name = "declared file loading requires explicit renderer authority";
    ok =
      contains "broken = 123;" declaredFileRendered
      && contains "broken = 123;" trustedFileProfileRendered
      && !guardedFileReport.success;
  }
  {
    name = "unrecognized source loading policies never grant read authority";
    ok =
      contains "file source loading disabled" unrecognizedLoadingRendered
      && !contains "broken = 123;" unrecognizedLoadingRendered;
  }
  {
    name = "source hash mismatches suppress stale excerpts";
    ok =
      contains "source hash mismatch" staleSourceRendered
      && !contains "staleContent = true;" staleSourceRendered;
  }
  {
    name = "missing file sources degrade to their location";
    ok =
      contains "missing.nix:2:1" missingSourceRendered
      && contains "source unavailable; location only" missingSourceRendered;
  }
  {
    name = "unusable declared paths degrade instead of aborting rendering";
    ok =
      contains "unusable.nix:1:1" relativePathRendered
      && contains "source unavailable; location only" relativePathRendered
      && contains "unusable.nix:1:1" emptyPathRendered
      && contains "source unavailable; location only" emptyPathRendered
      && contains "source unavailable; location only" defaultPathRendered;
  }
  {
    name = "a declared directory degrades instead of aborting rendering";
    ok =
      contains "unusable.nix:1:1" directoryPathRendered
      && contains "source unavailable; location only" directoryPathRendered;
  }
  {
    name = "out-of-bounds spans are explained without masking diagnostics";
    ok =
      contains "first.nix:99:1" (d.render.default outOfBoundsReport)
      && contains "source span is out of bounds" (d.render.default outOfBoundsReport);
  }
  {
    name = "complete line-column spans are checked against source bounds";
    ok =
      contains "first.nix:1:99" (d.render.default outOfBoundsColumnReport)
      && contains "source span is out of bounds" (d.render.default outOfBoundsColumnReport)
      && !contains "────────────────" (d.render.default outOfBoundsColumnReport);
  }
  {
    name = "exclusive byte-span ends are checked against source bounds";
    ok =
      contains "first.nix:byte 1+1000" (d.render.default outOfBoundsByteEndReport)
      && contains "source span is out of bounds" (d.render.default outOfBoundsByteEndReport);
  }
  {
    name = "one-past-line-end points remain valid";
    ok =
      contains "first.nix:1:13" (d.render.default endOfLinePointReport)
      && !contains "source span is out of bounds" (d.render.default endOfLinePointReport);
  }
  {
    name = "causal graph renders causes";
    ok =
      d.render.compact causalReport == builtins.concatStringsSep "\n" [
        "error[test.blocked]: dependent computation blocked"
        "caused by:"
        "  error[test.root]: root cause"
      ];
  }
  {
    name = "unreachable diagnostics neither block nor render";
    ok =
      orphanGuard.success
      && orphanGuard.value
      && d.report.errors orphanReport == [ ]
      && orphanInspection.unreachable == [ "orphan" ];
  }
  {
    name = "reachable nested errors block through their root context";
    ok =
      d.report.errors nestedErrorReport == [ "failure" ]
      && contains "operation could not finish" nestedErrorRendered
      && contains "underlying failure" nestedErrorRendered
      && contains "caused by:" nestedErrorRendered;
  }
  {
    name = "safe renderer falls back when rendering throws";
    ok = fallback == "[provider.ambiguous] multiple providers match executor";
  }
  {
    name = "report combination preserves roots";
    ok =
      builtins.length
        (d.report.combine [
          ambiguousReport
          warningReport
        ]).roots == 2;
  }
  {
    name = "location-only sources do not serialize or render sensitive content";
    ok =
      contains "secrets.nix:1:12" sensitiveRendered
      && !contains "TOPSECRET" sensitiveRendered
      && !contains "TOPSECRET" (builtins.toJSON sensitiveReport)
      && !(builtins.head (builtins.attrValues sensitiveReport.sources) ? content)
      && !(builtins.head (builtins.attrValues sensitiveReport.sources) ? hash);
  }
  {
    name = "UTF-8 byte spans resolve to source lines";
    ok =
      contains "bytes.txt:2:1" (d.render.default byteReport)
      && contains "xyz" (d.render.default byteReport);
  }
  {
    name = "unavailable byte spans retain location information";
    ok = contains "hidden.bin:byte 2+3" (d.render.default hiddenByteReport);
  }
  {
    # Each fallback snippet prepares its line once, so its marker is aligned by
    # construction; a merged layout would have to clip the line two ways.
    name = "differently clipped start lines fall back to separate snippets";
    ok =
      countMatches "clip\\.nix:1:1\n" sameLineClipRendered == 1
      && contains "clip.nix:1:210" sameLineClipRendered
      && contains "───── start" sameLineClipRendered
      && contains "───── end" sameLineClipRendered
      && contains "clip.nix:1:210" narrowLineBytesRendered
      && contains "1 │ alpha = xxxxxxxxxx..." narrowLineBytesRendered
      && contains "───── start" narrowLineBytesRendered
      && contains "───── end" narrowLineBytesRendered;
  }
  {
    name = "a trailing newline does not add a phantom source line";
    ok =
      contains "2 │ two" trailingNewlineRendered
      && !contains "3 │" trailingNewlineRendered
      && contains "2 │ ┗ two" wholeFileSpanRendered
      && !contains "3 │" wholeFileSpanRendered;
  }
  {
    name = "rendered rows carry no trailing whitespace";
    ok =
      builtins.all (value: builtins.all (row: builtins.match ".*[ ]" row == null) (renderedRows value))
        [
          trailingNewlineRendered
          wholeFileSpanRendered
          showcaseRendered
          (d.render.default showcaseReport)
          (d.render.ascii showcaseReport)
          multiSourceRendered
        ];
  }
  {
    name = "tab expansion follows tab stops";
    ok = contains "x   bad = true;" (d.render.default tabReport);
  }
  {
    name = "tight source windows always include the labeled line";
    ok =
      contains "10 │ line 10" tightWindowRendered
      && contains "target" tightWindowRendered
      && contains "source lines omitted" tightWindowRendered
      && !contains "2 │ line 2" tightWindowRendered;
  }
  {
    name = "long source lines are clipped around the labeled column";
    ok =
      builtins.stringLength longLineRendered < 500
      && contains "..." longLineRendered
      && contains "target" longLineRendered;
  }
  {
    name = "overlapping labels share one source window";
    ok =
      countMatches "overlap.nix" overlappingRendered == 1
      && countMatches "executor = badProvider;" overlappingRendered == 1
      && contains "complete assignment" overlappingRendered
      && contains "invalid provider" overlappingRendered
      && contains "affected target" overlappingRendered
      && contains "━" overlappingRendered
      && contains "─" overlappingRendered;
  }
  {
    name = "multiline labels render start, continuation, and exclusive end";
    ok =
      contains "(spans lines 2–5)" multilineRendered
      && contains "2 │ ┏" multilineRendered
      && contains "3 │ ┃" multilineRendered
      && contains "5 │ ┗" multilineRendered
      && !contains "spans lines 2–6" multilineRendered;
  }
  {
    name = "multiline rails have an ASCII rendering";
    ok =
      contains "(spans lines 2-5)" multilineAsciiRendered
      && contains "2 | !" multilineAsciiRendered
      && contains "3 | !" multilineAsciiRendered
      && contains "5 | !" multilineAsciiRendered;
  }
  {
    name = "long multiline spans retain both endpoints under source limits";
    ok =
      contains "2 │ ┏ row 2" longMultilineRendered
      && contains "39 │ ┗ row 39" longMultilineRendered
      && contains "34 source lines omitted" longMultilineRendered
      && !contains "row 20" longMultilineRendered;
  }
  {
    name = "per-diagnostic collection limits report omissions";
    ok =
      contains "note 0" boundedCollectionsRendered
      && contains "note 1" boundedCollectionsRendered
      && !contains "note 2" boundedCollectionsRendered
      && contains "3 additional notes omitted" boundedCollectionsRendered;
  }
  {
    name = "individual diagnostic and label texts are bounded";
    ok =
      builtins.stringLength hugeTextRendered < 1000
      && contains "..." hugeTextRendered
      && !contains hugeText hugeTextRendered;
  }
  {
    name = "UTF-8 text is never truncated through a byte sequence";
    ok =
      builtins.isString (builtins.toJSON unicodeBoundaryRendered)
      && contains "<oversized text>" unicodeBoundaryRendered;
  }
  {
    name = "rendered fields and source lines neutralize terminal controls";
    ok =
      !contains escapeCharacter hostileTextRendered
      && contains "first line\\nsecond line?[31m" hostileTextRendered
      && contains "label\\ncontinuation" hostileTextRendered
      && contains "value = ?[31mred;" hostileTextRendered;
  }
  {
    name = "oversized non-ASCII source lines are omitted safely";
    ok =
      builtins.isString (builtins.toJSON oversizedUnicodeLineRendered)
      && contains "<oversized non-ASCII source line omitted>" oversizedUnicodeLineRendered;
  }
  {
    name = "one global budget bounds nested diagnostic rendering";
    ok =
      contains "budget child 0" renderBudgetOutput
      && contains "budget child 1" renderBudgetOutput
      && !contains "budget child 2" renderBudgetOutput
      && contains "3 additional relations omitted" renderBudgetOutput;
  }
  {
    name = "one global byte budget bounds rendered output";
    ok =
      builtins.stringLength outputByteBudgetRendered <= 1024
      && contains "diagnostic omitted by output byte limit" outputByteBudgetRendered
      &&
        builtins.all
          (
            budget:
            builtins.stringLength (d.render.custom { maxOutputBytes = budget; } wideErrorReport) <= budget
          )
          [
            1024
            1500
            2048
            4096
          ];
  }
  {
    name = "custom renderer options are normalized and clamped";
    ok = contains "[provider.ambiguous]" (
      d.render.custom {
        maxDiagnostics = -10;
        maxSourceLines = -1;
        tabWidth = 0;
      } ambiguousReport
    );
  }
  {
    name = "ANSI renderer colors semantic diagnostic elements";
    ok =
      contains "${escapeCharacter}[1;31merror" ansiRendered
      && contains "${escapeCharacter}[34m" ansiRendered
      && contains "${escapeCharacter}[32m  = help:" ansiRendered
      && !contains escapeCharacter (d.render.default ambiguousReport)
      && !contains escapeCharacter invalidColorRendered;
  }
  {
    name = "terminal width bounds graphical source rows";
    ok =
      contains "..." narrowWidthRendered
      &&
        builtins.stringLength narrowWidthRendered < builtins.stringLength (d.render.default longLineReport);
  }
  {
    name = "ASCII renderer avoids Unicode drawing characters";
    ok =
      !contains "╭" (d.render.ascii ambiguousReport)
      && contains "--> config.nix" (d.render.ascii ambiguousReport);
  }
  {
    # Checking the whole output rather than named glyphs also covers separators,
    # annotations, and anything added later.
    name = "ASCII profiles emit no non-ASCII bytes at all";
    ok =
      isPrintableAsciiText (d.render.ascii showcaseReport)
      && isPrintableAsciiText (d.render.ascii multilineReport)
      && isPrintableAsciiText (d.render.narrated showcaseReport)
      && isPrintableAsciiText (d.render.compact showcaseReport)
      && !isPrintableAsciiText (d.render.default showcaseReport);
  }
  {
    name = "narrated renderer describes source locations linearly";
    ok = contains "At config.nix:2:3" (d.render.narrated ambiguousReport);
  }
  {
    name = "foreign reports normalize malformed diagnostic entries";
    ok =
      builtins.isString (builtins.toJSON (d.report.fromValue malformedReport))
      && contains "[diagnostics::invalid-diagnostic]" (d.render.safeDefault malformedReport)
      && contains "diagnostic `bad` is malformed" (d.render.safeDefault malformedReport);
  }
  {
    name = "JSON helpers serialize and admit protocol reports";
    ok = d.report.isValue admittedJSONReport && d.report.toJSON admittedJSONReport == ambiguousJSON;
  }
  {
    name = "value admission rejects unsupported protocol versions explicitly";
    ok =
      contains "[diagnostics::unsupported-version]" (d.render.compact unsupportedVersionReport)
      && unsupportedVersionReport.diagnostics."diagnostic-0".data.diagnostics.observed == 99;
  }
  {
    name = "wire shape checks are cheap and version aware";
    ok = d.report.isValue ambiguousReport && !d.report.isValue unsupportedVersionWire;
  }
  {
    name = "foreign report admission stops at structural limits";
    ok =
      contains "[diagnostics::report-limit]" (d.render.compact admissionLimitedReport)
      && admissionLimitedReport.diagnostics."diagnostic-0".data.diagnostics.kind == "report-limit";
  }
  {
    name = "thrown top-level wire fields become protocol diagnostics";
    ok = thrownTopLevelWire.success && contains "diagnostics::invalid-report" thrownTopLevelWire.value;
  }
  {
    name = "extension admission has width and node limits";
    ok = wideExtensionReport.diagnostics."diagnostic-0".data == { };
  }
  {
    name = "causal cycles are bounded and explained";
    ok = contains "diagnostic cycle to cycle" (d.render.compact cyclicReport);
  }
  {
    name = "graph validation reports causal cycles structurally";
    ok =
      !cyclicInspection.ok
      && builtins.length cyclicInspection.cycleWitnesses == 1
      && (builtins.head cyclicInspection.issues).code == "diagnostics::causal-cycle";
  }
  {
    name = "graph validation reports dangling edges and can surface them";
    ok =
      !danglingInspection.ok
      && builtins.length danglingInspection.dangling == 1
      && contains "dangling cause reference" (d.render.compact danglingValidated);
  }
  {
    name = "guard treats invalid warning graphs as protocol errors";
    ok = !danglingWarningGuard.success;
  }
  {
    name = "guard graph validation cannot be bypassed";
    ok = !graphBypassAttempt.success;
  }
  {
    name = "graph validation stops at explicit safety limits";
    ok =
      !deepGraphInspection.ok
      && deepGraphInspection.truncated
      && builtins.any (issue: issue.code == "diagnostics::graph-limit") deepGraphInspection.issues;
  }
  {
    name = "incomplete graph validation warns but cannot authorize a clean report";
    ok =
      builtins.all (
        issue: issue.code != "diagnostics::graph-limit" || issue.severity == "warning"
      ) deepGraphInspection.issues
      && d.report.errors deepWarningGraphReport == [ ]
      && d.report.hasErrors deepWarningGraphReport == false
      && !deepWarningGuarded.success;
  }
  {
    name = "renderer reports omitted diagnostics when limited";
    ok = contains "1 additional diagnostics omitted" (
      d.render.custom { maxDiagnostics = 1; } (
        d.report.combine [
          ambiguousReport
          warningReport
        ]
      )
    );
  }
  {
    name = "anonymous diagnostics receive report-local positional IDs";
    ok =
      (d.report.fromList [
        ambiguous
        ambiguous
      ]).roots == [
        "diagnostic-0"
        "diagnostic-1"
      ];
  }
  {
    name = "empty native IDs fall back to generated report-local IDs";
    ok =
      (d.report.fromList [
        (d.error {
          id = "";
          message = "empty ID";
          causes = [ "" ];
        })
      ]).roots == [ "diagnostic-0" ];
  }
  {
    name = "invalid explicit native roots become protocol diagnostics";
    ok =
      let
        report = d.report.make {
          diagnostics = [
            (d.warning {
              id = "valid";
              message = "otherwise valid";
            })
          ];
          roots = [ "" ];
        };
      in
      contains "[diagnostics::invalid-id]" (d.render.compact report)
      && !(builtins.tryEval (
        d.guard {
          inherit report;
          value = true;
        }
      )).success;
  }
  {
    name = "root replacement cannot silently discard invalid IDs";
    ok =
      !invalidWithRootsGuard.success
      && contains "[diagnostics::invalid-id]" (d.render.compact invalidWithRoots);
  }
  {
    name = "collision rewriting preserves the report-local ID bound";
    ok =
      d.report.isValue maximumIdCombined
      && builtins.all (id: builtins.stringLength id <= 256) (
        builtins.attrNames maximumIdCombined.diagnostics
      );
  }
  {
    name = "native source registry keys normalize to valid IDs";
    ok =
      d.report.isValue normalizedSourceKeyReport
      && builtins.all (id: builtins.stringLength id <= 256) (
        builtins.attrNames normalizedSourceKeyReport.sources
      );
  }
  {
    name = "wire admission rejects oversized report-local IDs";
    ok =
      let
        oversized = builtins.concatStringsSep "" (builtins.genList (_: "x") 300);
        admitted = d.report.fromValue {
          format = "nix-diagnostics";
          version = 1;
          sources = { };
          diagnostics = {
            "${oversized}" = ambiguousReport.diagnostics."diagnostic-0";
          };
          roots = [ oversized ];
        };
      in
      contains "[diagnostics::invalid-report]" (d.render.compact admitted);
  }
  {
    name = "graph validation reports dangling source references";
    ok =
      !danglingSourceInspection.ok
      && builtins.any (
        issue:
        issue.code == "diagnostics::dangling-reference" && issue.data.diagnostics.relation == "source"
      ) danglingSourceInspection.issues;
  }
  {
    name = "combining reports rewrites colliding diagnostic and source IDs";
    ok =
      builtins.length collisionCombined.roots == 2
      && builtins.length (builtins.attrNames collisionCombined.diagnostics) == 2
      && builtins.length (builtins.attrNames collisionCombined.sources) == 2
      && secondCollisionSource != "shared-source"
      && (builtins.head secondCollision.context).source == secondCollisionSource
      && (builtins.head (builtins.head secondCollision.suggestions).edits).source == secondCollisionSource
      && contains "firstValue" collisionRendered
      && contains "secondValue" collisionRendered;
  }
  {
    name = "combining reports rewrites causal edges after ID collisions";
    ok =
      rewrittenRootId != "root"
      && rewrittenCauseId != "cause"
      && collidingGraphCombined.diagnostics.${rewrittenCauseId}.message == "second cause"
      && (d.report.validate collidingGraphCombined).ok;
  }
  {
    name = "combining preserves distinct causes under identical parents";
    ok =
      builtins.length sharedRootCombined.roots == 2
      && builtins.length (builtins.attrNames sharedRootCombined.diagnostics) == 4
      && builtins.length sharedRootReachable == 4
      && contains "first underlying failure" sharedRootRendered
      && contains "second underlying failure" sharedRootRendered
      && (d.report.validate sharedRootCombined).ok;
  }
  {
    name = "combining compatible reports deduplicates their entries";
    ok =
      compatibleCombined.roots == [ "shared-diagnostic" ]
      && builtins.length (builtins.attrNames compatibleCombined.diagnostics) == 1
      && builtins.length (builtins.attrNames compatibleCombined.sources) == 1;
  }
  {
    name = "conflicting diagnostic IDs are rejected within one report";
    ok =
      contains "[diagnostics::duplicate-id]" duplicateDiagnosticRendered
      && contains "first definition" duplicateDiagnosticRendered
      && !contains "second definition" duplicateDiagnosticRendered;
  }
  {
    name = "conflicting source IDs never render either source body";
    ok =
      contains "[diagnostics::duplicate-id]" duplicateSourceRendered
      && !contains "first secret-ish content" duplicateSourceRendered
      && !contains "second secret-ish content" duplicateSourceRendered
      && !(duplicateSourceReport.sources."duplicate-source" ? content);
  }
  {
    name = "forged source markers cannot bypass JSON normalization";
    ok =
      builtins.isString (builtins.toJSON forgedSourceReport)
      && forgedSourceReport.sources.forged.content == null
      && forgedSourceReport.sources.forged.origin == { kind = "virtual"; };
  }
  {
    name = "cycles made only from related edges are valid";
    ok = relatedCycleInspection.ok && relatedCycleInspection.cycleWitnesses == [ ];
  }
  {
    name = "foreign label admission isolates malformed labels";
    ok =
      contains "config.nix:2:3" partiallyBrokenLabelsRendered
      && contains "<missing-source>:1:1" partiallyBrokenLabelsRendered
      && !contains "[provider.ambiguous] multiple providers" partiallyBrokenLabelsRendered;
  }
  {
    name = "UTF-8 byte offsets account for CRLF line endings";
    ok =
      contains "crlf.txt:2:1" (d.render.default crlfReport)
      && contains "2 │ bc" (d.render.default crlfReport)
      && !contains "\r" (d.render.default crlfReport);
  }
  {
    name = "structured suggestions normalize applicability and edits";
    ok =
      structuredSuggestion.applicability == "manual"
      && builtins.length structuredSuggestion.edits == 1
      && (builtins.head structuredSuggestion.edits).source == firstSource
      && (builtins.head structuredSuggestion.edits).replacement == "fixed"
      && (builtins.head structuredSuggestionReport.diagnostics."diagnostic-0".suggestions).edits != [ ]
      &&
        (builtins.head
          (builtins.head structuredSuggestionReport.diagnostics."diagnostic-0".suggestions).edits
        ).source == firstSource.id
      && builtins.hasAttr firstSource.id structuredSuggestionReport.sources
      && builtins.isString (builtins.toJSON structuredSuggestionReport);
  }
  {
    name = "structured suggestions render applicability and edit previews";
    ok =
      contains "suggestion (manual): replace it" structuredSuggestionRendered
      && contains "first.nix:1:1" structuredSuggestionRendered
      && contains "replace with \"fixed\"" structuredSuggestionRendered
      && contains "suggestion (manual): replace it" compactSuggestionRendered
      && !contains "replace with" compactSuggestionRendered;
  }
  {
    name = "suggestion edits obey source snippet policy and edit hashes";
    ok =
      contains "sensitive-edit.nix:byte 4+6" sensitiveEditRendered
      && !contains "sensitive-edit.nix:2:" sensitiveEditRendered
      && contains "first.nix:byte 0+5" staleEditRendered
      && !contains "first.nix:1:1" staleEditRendered;
  }
  {
    name = "suggestion edit previews have a local renderer limit";
    ok =
      contains "replace with \"0\"" boundedSuggestionEditsRendered
      && contains "replace with \"1\"" boundedSuggestionEditsRendered
      && !contains "replace with \"2\"" boundedSuggestionEditsRendered
      && contains "3 additional suggestion edits omitted" boundedSuggestionEditsRendered;
  }
  {
    name = "unsafe machine suggestions are downgraded";
    ok =
      unsafeMachineSuggestion.applicability == "maybe" && emptyMachineSuggestion.applicability == "maybe";
  }
  {
    name = "native labels accept explicitly registered source IDs";
    ok =
      d.report.isValue explicitSourceIdReport
      && contains "first = bad;" (d.render.default explicitSourceIdReport);
  }
  {
    name = "structured contexts register and serialize source references";
    ok =
      d.report.isValue structuredContextReport
      && builtins.hasAttr firstSource.id structuredContextReport.sources
      && builtins.hasAttr secondSource.id structuredContextReport.sources
      &&
        (builtins.head structuredContextReport.diagnostics."diagnostic-0".context).source == firstSource.id
      &&
        (builtins.head (builtins.tail structuredContextReport.diagnostics."diagnostic-0".context))
        .label.source == secondSource.id;
  }
  {
    name = "structured context frames render their source locations";
    ok =
      contains "= context: while reading the first definition (first.nix:1:1)" structuredContextRendered
      && contains "= context: from a labeled context (second.nix:1:1)" structuredContextRendered
      && contains "= context: at first.nix:1:3" locationOnlyContextRendered
      && contains "= context: a plain string frame" locationOnlyContextRendered
      && !contains "opaque producer data" locationOnlyContextRendered;
  }
  {
    name = "guard and combine contain malformed outer specifications";
    ok =
      contains "[diagnostics::invalid-report]" (d.render.compact (d.report.combine "not a list"))
      # Malformed booleans fall back to their defaults instead of raising a type
      # error, while a missing payload stays a caller mistake and a malformed
      # report stays a diagnostic.
      &&
        (d.guard {
          report = adviceOnlyReport;
          emitWarnings = 0;
          emitAdvice = "yes";
          value = "payload";
        }) == "payload"
      && !(builtins.tryEval (d.guard { report = emptyReport; })).success
      && !(builtins.tryEval (d.guard (_: true))).success
      && !(builtins.tryEval (
        d.guard {
          report = _: true;
          value = "payload";
        }
      )).success;
  }
  {
    name = "oversized diagnostic codes are shortened, not discarded";
    ok =
      longCodeDiagnostic.code == builtins.concatStringsSep "" (builtins.genList (_: "c") 256)
      && longUnicodeCodeDiagnostic.code == "diagnostics::uncoded";
  }
  {
    name = "public constructors contain malformed outer values";
    ok = builtins.all (value: builtins.isString (builtins.toJSON value)) malformedConstructorValues;
  }
  {
    name = "non-JSON extension values are dropped during normalization";
    ok =
      builtins.isString (builtins.toJSON unsafePayloadReport)
      && unsafePayloadReport.diagnostics."diagnostic-0".data == { }
      && unsafePayloadReport.diagnostics."diagnostic-0".suggestions == [ ];
  }
  {
    name = "thrown diagnostic fields normalize without masking the report";
    ok =
      builtins.isString (builtins.toJSON thrownFieldsReport)
      && thrownFieldsReport.diagnostics."diagnostic-0".message == "invalid diagnostic message"
      && thrownFieldsReport.diagnostics."diagnostic-0".data == { };
  }
  {
    name = "malformed spans are clamped to valid one-based ranges";
    ok =
      d.span.range {
        start = {
          line = -2;
          column = 0;
        };
        end = {
          line = -3;
          column = -4;
        };
      } == {
        encoding = "line-column";
        start = {
          line = 1;
          column = 1;
        };
        end = {
          line = 1;
          column = 1;
        };
      };
  }
  {
    name = "thrown report thunks become renderable protocol diagnostics";
    ok =
      d.render.safeDefault (throw "malformed report thunk")
      == "error[diagnostics::invalid-report]: diagnostic report evaluation failed";
  }
]
