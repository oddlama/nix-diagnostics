{
  internal,
  profiles,
  reportLib,
  sourceRenderer,
}:
let
  mergeOptions = base: overrides: base // (if builtins.isAttrs overrides then overrides else { });

  boundedInt =
    minimum: maximum: fallback: value:
    internal.max minimum (internal.min maximum (internal.safeInt fallback value));

  normalizeOptions =
    base: overrides:
    let
      raw = mergeOptions base overrides;
    in
    {
      mode =
        let
          value = internal.safeString base.mode (raw.mode or base.mode);
        in
        if
          builtins.elem value [
            "graphical"
            "narrated"
            "compact"
          ]
        then
          value
        else
          base.mode;
      charset =
        if internal.safeString base.charset (raw.charset or base.charset) == "ascii" then
          "ascii"
        else
          "unicode";
      snippets = internal.safeBool base.snippets (raw.snippets or base.snippets);
      sourceLoading =
        if
          internal.safeString base.sourceLoading (raw.sourceLoading or base.sourceLoading) == "embedded-only"
        then
          "embedded-only"
        else
          "declared-files";
      contextLines = boundedInt 0 100 base.contextLines (raw.contextLines or base.contextLines);
      tabWidth = boundedInt 1 16 base.tabWidth (raw.tabWidth or base.tabWidth);
      maxDiagnostics = boundedInt 1 1000 base.maxDiagnostics (raw.maxDiagnostics or base.maxDiagnostics);
      maxRelatedDepth = boundedInt 0 100 base.maxRelatedDepth (
        raw.maxRelatedDepth or base.maxRelatedDepth
      );
      maxLabelsPerDiagnostic = boundedInt 0 1000 base.maxLabelsPerDiagnostic (
        raw.maxLabelsPerDiagnostic or base.maxLabelsPerDiagnostic
      );
      maxRelationsPerDiagnostic = boundedInt 0 1000 base.maxRelationsPerDiagnostic (
        raw.maxRelationsPerDiagnostic or base.maxRelationsPerDiagnostic
      );
      maxNotesPerDiagnostic = boundedInt 0 1000 base.maxNotesPerDiagnostic (
        raw.maxNotesPerDiagnostic or base.maxNotesPerDiagnostic
      );
      maxHelpPerDiagnostic = boundedInt 0 1000 base.maxHelpPerDiagnostic (
        raw.maxHelpPerDiagnostic or base.maxHelpPerDiagnostic
      );
      maxSuggestionsPerDiagnostic = boundedInt 0 1000 base.maxSuggestionsPerDiagnostic (
        raw.maxSuggestionsPerDiagnostic or base.maxSuggestionsPerDiagnostic
      );
      maxContextsPerDiagnostic = boundedInt 0 1000 base.maxContextsPerDiagnostic (
        raw.maxContextsPerDiagnostic or base.maxContextsPerDiagnostic
      );
      maxSourceLines = boundedInt 1 1000 base.maxSourceLines (raw.maxSourceLines or base.maxSourceLines);
      maxLineBytes = boundedInt 16 16384 base.maxLineBytes (raw.maxLineBytes or base.maxLineBytes);
      maxTextBytes = boundedInt 32 16384 base.maxTextBytes (raw.maxTextBytes or base.maxTextBytes);
      maxUnderline = boundedInt 1 1000 base.maxUnderline (raw.maxUnderline or base.maxUnderline);
      emitWarnings = internal.safeBool base.emitWarnings (raw.emitWarnings or base.emitWarnings);
      emitAdvice = internal.safeBool base.emitAdvice (raw.emitAdvice or base.emitAdvice);
      throwStyle = internal.safeBool base.throwStyle (raw.throwStyle or base.throwStyle);
    }
    // (
      if raw ? rootIds && builtins.isList raw.rootIds then
        { rootIds = internal.idsOnly raw.rootIds; }
      else
        { }
    );

  bound =
    limit: values:
    let
      list = if builtins.isList values then values else [ ];
      selected = internal.take limit list;
    in
    {
      inherit selected;
      omitted = builtins.length list - builtins.length selected;
    };

  omission =
    noun: count:
    if count == 0 then [ ] else [ "  = note: ${toString count} additional ${noun} omitted" ];

  truncateText =
    options: fallback: value:
    let
      safe = internal.safeString fallback value;
      size = builtins.stringLength safe;
    in
    if size <= options.maxTextBytes then
      safe
    else
      builtins.substring 0 (options.maxTextBytes - 3) safe + "...";

  headline =
    options: topLevel: diagnostic:
    let
      severity = internal.safeString "error" (diagnostic.severity or "error");
      code = truncateText options "diagnostics::uncoded" (diagnostic.code or "diagnostics::uncoded");
      message = truncateText options "invalid diagnostic message" (
        diagnostic.message or "invalid diagnostic message"
      );
      codeSuffix = if code == "" then "" else "[${code}]";
    in
    if options.throwStyle && topLevel then
      "${if code == "" then "" else "[${code}] "}${message}"
    else
      "${severity}${codeSuffix}: ${message}";

  renderSuggestion =
    options: suggestion:
    if builtins.isAttrs suggestion then
      "  = suggestion: ${
          truncateText options "suggested change" (suggestion.message or "suggested change")
        }"
    else
      "  = suggestion: suggested change";

  renderText =
    options: kind: value:
    "  = ${kind}: ${truncateText options "invalid ${kind}" value}";

  renderDiagnostic =
    {
      report,
      options,
      id,
      loadedSources ? { },
      depth ? 0,
      visited ? { },
      topLevel ? false,
    }:
    if depth > options.maxRelatedDepth then
      "... diagnostic relation depth limit reached"
    else if builtins.hasAttr id visited then
      "... diagnostic cycle to ${id}"
    else if !builtins.hasAttr id report.diagnostics then
      "[diagnostics::missing] referenced diagnostic ${id} is missing"
    else if !builtins.isAttrs report.diagnostics.${id} then
      "[diagnostics::invalid-diagnostic] diagnostic ${id} is malformed"
    else
      let
        diagnostic = report.diagnostics.${id};
        nextVisited = visited // {
          "${id}" = true;
        };
        boundedLabels = bound options.maxLabelsPerDiagnostic (diagnostic.labels or [ ]);
        labels = builtins.map (
          value:
          let
            attempted = internal.forceTry (
              sourceRenderer.render {
                inherit report options loadedSources;
                label = value;
              }
            );
          in
          if attempted.success then attempted.value else "  --> <source>\n     = label rendering unavailable"
        ) boundedLabels.selected;
        boundedNotes = bound options.maxNotesPerDiagnostic (diagnostic.notes or [ ]);
        notes = builtins.map (renderText options "note") boundedNotes.selected;
        boundedHelp = bound options.maxHelpPerDiagnostic (diagnostic.help or [ ]);
        help = builtins.map (renderText options "help") boundedHelp.selected;
        safeUrl = internal.safeString null (diagnostic.url or null);
        url =
          if safeUrl == null then
            [ ]
          else
            [ "  = more information: ${truncateText options "invalid URL" safeUrl}" ];
        boundedSuggestions = bound options.maxSuggestionsPerDiagnostic (diagnostic.suggestions or [ ]);
        suggestions = builtins.map (renderSuggestion options) boundedSuggestions.selected;
        boundedContexts = bound options.maxContextsPerDiagnostic (diagnostic.context or [ ]);
        contexts = internal.concatMap (
          value:
          let
            direct = internal.safeString null value;
            nested = if builtins.isAttrs value then internal.safeString null (value.message or null) else null;
            message = if direct != null then direct else nested;
          in
          if message == null then
            [ ]
          else
            [ "  = context: ${truncateText options "invalid context" message}" ]
        ) boundedContexts.selected;
        boundedCauses = bound options.maxRelationsPerDiagnostic (diagnostic.causes or [ ]);
        remainingRelations = options.maxRelationsPerDiagnostic - builtins.length boundedCauses.selected;
        boundedRelated = bound remainingRelations (diagnostic.related or [ ]);
        causes = builtins.map (
          cause:
          "caused by:\n"
          + internal.indent "  " (renderDiagnostic {
            inherit report options loadedSources;
            id = internal.safeString "<invalid-reference>" cause;
            depth = depth + 1;
            visited = nextVisited;
          })
        ) boundedCauses.selected;
        related = builtins.map (
          item:
          "related:\n"
          + internal.indent "  " (renderDiagnostic {
            inherit report options loadedSources;
            id = internal.safeString "<invalid-reference>" item;
            depth = depth + 1;
            visited = nextVisited;
          })
        ) boundedRelated.selected;
        omittedRelations = boundedCauses.omitted + boundedRelated.omitted;
      in
      builtins.concatStringsSep "\n" (
        [ (headline options topLevel diagnostic) ]
        ++ labels
        ++ omission "labels" boundedLabels.omitted
        ++ contexts
        ++ omission "context entries" boundedContexts.omitted
        ++ notes
        ++ omission "notes" boundedNotes.omitted
        ++ help
        ++ omission "help entries" boundedHelp.omitted
        ++ url
        ++ suggestions
        ++ omission "suggestions" boundedSuggestions.omitted
        ++ causes
        ++ related
        ++ omission "relations" omittedRelations
      );

  selectRootIds = options: report: options.rootIds or report.roots;

  renderWith =
    profile: overrides: value:
    let
      report = reportLib.normalize value;
      options = normalizeOptions profile overrides;
      requested = selectRootIds options report;
      selected = internal.take options.maxDiagnostics requested;
      loadedSources = internal.mapAttrs (_: sourceRenderer.load options) report.sources;
      rendered = builtins.genList (
        index:
        renderDiagnostic {
          inherit report options loadedSources;
          id = internal.safeString "<invalid-root>" (builtins.elemAt selected index);
          topLevel = options.throwStyle && index == 0;
        }
      ) (builtins.length selected);
      omitted = builtins.length requested - builtins.length selected;
    in
    builtins.concatStringsSep "\n\n" (
      rendered
      ++ (if omitted > 0 then [ "... ${toString omitted} additional diagnostics omitted" ] else [ ])
    );

  default = renderWith profiles.default { };
  ascii = renderWith profiles.ascii { };
  narrated = renderWith profiles.narrated { };
  compact = renderWith profiles.compact { };

  custom = options: value: renderWith profiles.default options value;

  forThrow =
    value:
    let
      normalized = reportLib.normalize value;
      roots = reportLib.rootIdsBySeverity "error" normalized;
    in
    renderWith profiles.default {
      throwStyle = true;
      rootIds = roots;
    } normalized;

  forWarning =
    {
      includeAdvice ? false,
    }:
    value:
    let
      normalized = reportLib.normalize value;
      roots =
        reportLib.rootIdsBySeverity "warning" normalized
        ++ (if includeAdvice then reportLib.rootIdsBySeverity "advice" normalized else [ ]);
    in
    renderWith profiles.default {
      throwStyle = true;
      rootIds = internal.unique roots;
    } normalized;

  emergency =
    value:
    let
      normalized = reportLib.normalize value;
      errors = reportLib.errors normalized;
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
            "[${internal.safeString "diagnostics::uncoded" (diagnostic.code or "diagnostics::uncoded")}] ${
              internal.safeString "invalid diagnostic message" (
                diagnostic.message or "invalid diagnostic message"
              )
            }"
          else
            "[diagnostics::invalid-diagnostic] diagnostic ${id} is malformed"
        else
          "[diagnostics::missing] referenced diagnostic ${id} is missing"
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
  safeThrow = safe forThrow;
  safeWarning = options: value: safe (forWarning options) value;
in
{
  inherit
    ascii
    compact
    custom
    default
    emergency
    forThrow
    forWarning
    narrated
    renderDiagnostic
    safe
    safeDefault
    safeThrow
    safeWarning
    ;
}
