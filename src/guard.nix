{
  internal,
  render,
  report,
}:
let
  guard =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      base = report.normalize (attrs.report or null);
      normalized = report.withValidation base;
      errors = report.errors normalized;
      warnings = report.warnings normalized;
      advice = report.advice normalized;
      emitWarnings = internal.safeBool true (attrs.emitWarnings or true);
      emitAdvice = internal.safeBool false (attrs.emitAdvice or false);
      warningIds = warnings ++ (if emitAdvice then advice else [ ]);
      renderOptions = internal.safeAttrs { } (attrs.renderOptions or { });
      # A malformed report is data and becomes a diagnostic, but a guard with
      # nothing to guard is a caller mistake with no useful fallback.
      value =
        if attrs ? value then
          attrs.value
        else
          throw "nix-diagnostics: guard requires a `value` attribute to guard";
    in
    if errors != [ ] then
      throw (render.safeThrowWith renderOptions normalized)
    else if emitWarnings && warningIds != [ ] then
      builtins.warn (render.safeWarningWith renderOptions {
        includeAdvice = emitAdvice;
      } normalized) value
    else
      value;
in
{
  inherit guard;
}
