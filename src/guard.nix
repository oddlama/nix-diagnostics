{ render, report }:
let
  guard =
    specification:
    let
      base = report.normalize specification.report;
      normalized = if specification.validateGraph or true then report.withValidation base else base;
      errors = report.errors normalized;
      warnings = report.warnings normalized;
      advice = report.advice normalized;
      emitWarnings = specification.emitWarnings or true;
      emitAdvice = specification.emitAdvice or false;
      warningIds = warnings ++ (if emitAdvice then advice else [ ]);
      renderOptions =
        let
          attempted = builtins.tryEval (specification.renderOptions or { });
        in
        if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
    in
    if errors != [ ] then
      throw (render.safeThrowWith renderOptions normalized)
    else if emitWarnings && warningIds != [ ] then
      builtins.warn (render.safeWarningWith renderOptions {
        includeAdvice = emitAdvice;
      } normalized) specification.value
    else
      specification.value;
in
{
  inherit guard;
}
