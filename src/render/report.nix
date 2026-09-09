{
  internal,
  profiles,
  reportLib,
  sourceRenderer,
}:
let
  ansiLib = import ./ansi.nix;
  optionsLib = import ./options.nix { inherit internal; };
  diagnosticRenderer = import ./diagnostic.nix {
    inherit internal profiles sourceRenderer;
  };
  inherit (optionsLib) normalizeOptions;
  inherit (diagnosticRenderer) renderDiagnostic renderDiagnosticResult;

  selectRootIds = options: report: options.rootIds or report.roots;

  separatorBytes = 2;

  # Split so the throw and warning profiles, which already hold a normalized
  # report to pick roots from, do not re-admit it a second time.
  renderNormalized =
    profile: overrides: report:
    let
      options = normalizeOptions profile overrides;
      requested = selectRootIds options report;
      selected = internal.take options.maxDiagnostics requested;
      omissionFor =
        count: (ansiLib.style options).note "... ${toString count} additional diagnostics omitted";
      loadedSources = internal.mapAttrs (_: sourceRenderer.load options) report.sources;
      # The trailing omission line is part of the rendering, so its worst case
      # is withheld from the budget up front rather than appended past it.
      omissionAllowance =
        builtins.stringLength (omissionFor (builtins.length requested)) + separatorBytes;
      rootState =
        builtins.foldl'
          (
            state: id:
            if state.remaining <= 0 || state.remainingBytes <= 0 then
              state // { omitted = state.omitted + 1; }
            else
              let
                separator = if state.index == 0 then 0 else separatorBytes;
                rendered = renderDiagnosticResult {
                  inherit report options loadedSources;
                  id = internal.safeString "<invalid-root>" id;
                  inherit (state) remaining;
                  remainingBytes = internal.max 0 (state.remainingBytes - separator);
                  topLevel = options.throwStyle && state.index == 0;
                };
              in
              {
                inherit (rendered) remaining remainingBytes;
                inherit (state) omitted;
                index = state.index + 1;
                rendered = state.rendered ++ [ rendered.text ];
              }
          )
          {
            remaining = options.maxRenderedDiagnostics;
            remainingBytes = internal.max 0 (options.maxOutputBytes - omissionAllowance);
            index = 0;
            omitted = 0;
            rendered = [ ];
          }
          selected;
      omitted = builtins.length requested - builtins.length selected + rootState.omitted;
    in
    builtins.concatStringsSep "\n\n" (
      builtins.filter (text: text != "") rootState.rendered
      ++ (if omitted > 0 then [ (omissionFor omitted) ] else [ ])
    );

  renderWith =
    profile: overrides: value:
    renderNormalized profile overrides (reportLib.normalize value);

  default = renderWith profiles.default { };
  ansi = renderWith profiles.ansi { };
  ascii = renderWith profiles.ascii { };
  files = renderWith profiles.files { };
  ansiFiles = renderWith profiles.ansiFiles { };
  narrated = renderWith profiles.narrated { };
  compact = renderWith profiles.compact { };

  custom = options: value: renderWith profiles.default options value;

  forThrowOf =
    overrides: normalized:
    let
      matching = reportLib.rootIdsBySeverityOf "error" normalized;
      # Rendering a report which carries no error must still describe it rather
      # than return an empty string. Unknown selection also falls back to roots.
      roots = if matching != null && matching != [ ] then matching else normalized.roots;
      requested = if builtins.isAttrs overrides then overrides else { };
    in
    renderNormalized profiles.default (
      requested
      // {
        throwStyle = true;
        rootIds = roots;
      }
    ) normalized;

  forThrowWith = overrides: value: forThrowOf overrides (reportLib.normalize value);
  forThrow = forThrowWith { };

  forWarningOf =
    overrides:
    {
      includeAdvice ? false,
    }:
    normalized:
    let
      warningRoots = reportLib.rootIdsBySeverityOf "warning" normalized;
      adviceRoots = if includeAdvice then reportLib.rootIdsBySeverityOf "advice" normalized else [ ];
      matching =
        if warningRoots == null || adviceRoots == null then
          normalized.roots
        else
          internal.unique (warningRoots ++ adviceRoots);
      roots = if matching != [ ] then matching else normalized.roots;
      requested = if builtins.isAttrs overrides then overrides else { };
    in
    renderNormalized profiles.default (
      requested
      // {
        throwStyle = true;
        rootIds = roots;
      }
    ) normalized;

  forWarningWith =
    overrides: options: value:
    forWarningOf overrides options (reportLib.normalize value);
  forWarning = forWarningWith { };

  emergency =
    value:
    let
      normalized = reportLib.normalize value;
      errors = (reportLib.severityIdsOf normalized).error;
      selected = if errors == [ ] then normalized.roots else errors;
    in
    builtins.concatStringsSep "\n" (
      builtins.map (
        id:
        if builtins.hasAttr id normalized.diagnostics then
          let
            diagnostic = normalized.diagnostics.${id};
          in
          if builtins.isAttrs diagnostic then
            "[${
              internal.truncateDisplay profiles.default.maxTextBytes "diagnostics::uncoded" (
                diagnostic.code or "diagnostics::uncoded"
              )
            }] ${
              internal.truncateDisplay profiles.default.maxTextBytes "invalid diagnostic message" (
                diagnostic.message or "invalid diagnostic message"
              )
            }"
          else
            "[diagnostics::invalid-diagnostic] diagnostic ${
              internal.truncateDisplay profiles.default.maxTextBytes "<invalid-id>" id
            } is malformed"
        else
          "[diagnostics::missing] referenced diagnostic ${
            internal.truncateDisplay profiles.default.maxTextBytes "<invalid-id>" id
          } is missing"
      ) selected
    );

  safe =
    renderer: value:
    let
      attempted = internal.forceTry (renderer value);
      fallback = if attempted.success then null else internal.forceTry (emergency value);
    in
    if attempted.success then
      attempted.value
    else if fallback.success then
      fallback.value
    else
      "[diagnostics::render-failed] diagnostic rendering failed";

  safeDefault = safe default;
  safeThrowWith = overrides: safe (forThrowWith overrides);
  # Sealed guard adapters preserve native admission on the normal render path.
  # They still use the source-free emergency fallback on renderer failure.
  safeThrowOf = overrides: safe (forThrowOf overrides);
  safeWarningOf = overrides: options: safe (forWarningOf overrides options);
  safeThrow = safeThrowWith { };
  safeWarningWith =
    overrides: options: value:
    safe (forWarningWith overrides options) value;
  safeWarning = safeWarningWith { };
in
{
  inherit
    ansi
    ansiFiles
    ascii
    compact
    custom
    default
    files
    emergency
    forThrow
    forThrowWith
    forWarning
    forWarningWith
    narrated
    renderDiagnostic
    safe
    safeDefault
    safeThrow
    safeThrowWith
    safeThrowOf
    safeWarningOf
    safeWarning
    safeWarningWith
    ;
}
