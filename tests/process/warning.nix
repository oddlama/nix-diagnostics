{ diagnostics }:
diagnostics.guard {
  report = diagnostics.report.fromList [
    (diagnostics.warning {
      code = "process.warning";
      message = "process-level warning";
    })
  ];
  value = 42;
}
