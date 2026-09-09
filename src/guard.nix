{
  internal,
  render,
  report,
}:
let
  guardOf =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      original = attrs.report;
      inspection = report.validateOf original;
      normalized = report.withValidationOf original;
      severities = report.severityIdsOf normalized;
      errors = severities.error;
      emitWarnings = internal.safeBool true (attrs.emitWarnings or true);
      emitAdvice = internal.safeBool false (attrs.emitAdvice or false);
      warningIds = severities.warning ++ (if emitAdvice then severities.advice else [ ]);
      renderOptions = internal.safeAttrs { } (attrs.renderOptions or { });
      # A malformed report is data and becomes a diagnostic, but a guard with
      # nothing to guard is a caller mistake with no useful fallback.
      value = attrs.value or (throw "nix-diagnostics: guard requires a `value` attribute to guard");
    in
    if inspection.truncated || errors != [ ] then
      throw (
        (
          if inspection.truncated then
            "[diagnostics::graph-incomplete] cannot authorize a value: graph validation is incomplete\n"
          else
            ""
        )
        + render.safeThrowWith renderOptions normalized
      )
    else if emitWarnings && warningIds != [ ] then
      builtins.warn (render.safeWarningWith renderOptions {
        includeAdvice = emitAdvice;
      } normalized) value
    else
      value;
  guard =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
    in
    guardOf (attrs // { report = report.normalize (attrs.report or null); });
in
{
  inherit guard guardOf;
}
