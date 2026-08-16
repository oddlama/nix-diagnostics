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
      maxDiagnostics = boundedInt 1 200 base.maxDiagnostics (raw.maxDiagnostics or base.maxDiagnostics);
      maxRenderedDiagnostics = boundedInt 1 500 base.maxRenderedDiagnostics (
        raw.maxRenderedDiagnostics or base.maxRenderedDiagnostics
      );
      maxOutputBytes = boundedInt 1024 1048576 base.maxOutputBytes (
        raw.maxOutputBytes or base.maxOutputBytes
      );
      maxRelatedDepth = boundedInt 0 32 base.maxRelatedDepth (
        raw.maxRelatedDepth or base.maxRelatedDepth
      );
      maxLabelsPerDiagnostic = boundedInt 0 64 base.maxLabelsPerDiagnostic (
        raw.maxLabelsPerDiagnostic or base.maxLabelsPerDiagnostic
      );
      maxRelationsPerDiagnostic = boundedInt 0 128 base.maxRelationsPerDiagnostic (
        raw.maxRelationsPerDiagnostic or base.maxRelationsPerDiagnostic
      );
      maxNotesPerDiagnostic = boundedInt 0 128 base.maxNotesPerDiagnostic (
        raw.maxNotesPerDiagnostic or base.maxNotesPerDiagnostic
      );
      maxHelpPerDiagnostic = boundedInt 0 128 base.maxHelpPerDiagnostic (
        raw.maxHelpPerDiagnostic or base.maxHelpPerDiagnostic
      );
      maxSuggestionsPerDiagnostic = boundedInt 0 64 base.maxSuggestionsPerDiagnostic (
        raw.maxSuggestionsPerDiagnostic or base.maxSuggestionsPerDiagnostic
      );
      maxContextsPerDiagnostic = boundedInt 0 128 base.maxContextsPerDiagnostic (
        raw.maxContextsPerDiagnostic or base.maxContextsPerDiagnostic
      );
      maxSourceLines = boundedInt 1 64 base.maxSourceLines (raw.maxSourceLines or base.maxSourceLines);
      maxLineBytes = boundedInt 16 4096 base.maxLineBytes (raw.maxLineBytes or base.maxLineBytes);
      maxTextBytes = boundedInt 32 8192 base.maxTextBytes (raw.maxTextBytes or base.maxTextBytes);
      maxUnderline = boundedInt 1 256 base.maxUnderline (raw.maxUnderline or base.maxUnderline);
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
    internal.truncateDisplay options.maxTextBytes fallback value;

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

  renderDiagnosticResult =
    {
      report,
      options,
      id,
      remaining,
      remainingBytes,
      loadedSources ? { },
      depth ? 0,
      visited ? { },
      topLevel ? false,
    }:
    let
      leaf =
        requestedText:
        let
          fits = builtins.stringLength requestedText <= remainingBytes;
          text = if fits then requestedText else "... diagnostic output byte limit reached";
        in
        {
          inherit text;
          remaining = internal.max 0 (remaining - 1);
          remainingBytes = if fits then remainingBytes - builtins.stringLength text else 0;
        };
    in
    if remaining <= 0 then
      {
        text = "... diagnostic rendering limit reached";
        remaining = 0;
        inherit remainingBytes;
      }
    else if remainingBytes <= 0 then
      {
        text = "... diagnostic output byte limit reached";
        remaining = 0;
        remainingBytes = 0;
      }
    else if depth > options.maxRelatedDepth then
      leaf "... diagnostic relation depth limit reached"
    else if builtins.hasAttr id visited then
      leaf "... diagnostic cycle to ${truncateText options "<invalid-id>" id}"
    else if !builtins.hasAttr id report.diagnostics then
      leaf "[diagnostics::missing] referenced diagnostic ${
        truncateText options "<invalid-id>" id
      } is missing"
    else if !builtins.isAttrs report.diagnostics.${id} then
      leaf "[diagnostics::invalid-diagnostic] diagnostic ${
        truncateText options "<invalid-id>" id
      } is malformed"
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
        relationItems =
          builtins.map (id: {
            heading = "caused by:";
            inherit id;
          }) boundedCauses.selected
          ++ builtins.map (id: {
            heading = "related:";
            inherit id;
          }) boundedRelated.selected;
        baseLines = [
          (headline options topLevel diagnostic)
        ]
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
        ++ omission "suggestions" boundedSuggestions.omitted;
        baseText = builtins.concatStringsSep "\n" baseLines;
        baseBytes = builtins.stringLength baseText;
        baseFits = baseBytes <= remainingBytes;
        relationState =
          builtins.foldl'
            (
              state: relation:
              if state.remaining <= 0 || state.remainingBytes <= 0 then
                state // { omitted = state.omitted + 1; }
              else
                let
                  nested = renderDiagnosticResult {
                    inherit report options loadedSources;
                    id = internal.safeString "<invalid-reference>" relation.id;
                    inherit (state) remaining remainingBytes;
                    depth = depth + 1;
                    visited = nextVisited;
                  };
                  relationText = "${relation.heading}\n${internal.indent "  " nested.text}";
                  overhead = builtins.stringLength relationText - builtins.stringLength nested.text + 1;
                  fits = overhead <= nested.remainingBytes;
                in
                {
                  inherit (nested) remaining;
                  remainingBytes = if fits then nested.remainingBytes - overhead else 0;
                  omitted = state.omitted + (if fits then 0 else 1);
                  lines = state.lines ++ (if fits then [ relationText ] else [ ]);
                }
            )
            {
              remaining = remaining - 1;
              remainingBytes = if baseFits then remainingBytes - baseBytes else 0;
              omitted = 0;
              lines = [ ];
            }
            (if baseFits then relationItems else [ ]);
        omittedRelations = boundedCauses.omitted + boundedRelated.omitted + relationState.omitted;
        omittedLines = omission "relations" omittedRelations;
        omittedText = builtins.concatStringsSep "\n" omittedLines;
        omissionBytes = if omittedLines == [ ] then 0 else builtins.stringLength omittedText + 1;
        includeOmission = omissionBytes <= relationState.remainingBytes;
        text =
          if !baseFits then
            "... diagnostic omitted by output byte limit"
          else
            builtins.concatStringsSep "\n" (
              baseLines ++ relationState.lines ++ (if includeOmission then omittedLines else [ ])
            );
      in
      {
        inherit text;
        inherit (relationState) remaining;
        remainingBytes =
          if !baseFits then
            0
          else if includeOmission then
            relationState.remainingBytes - omissionBytes
          else
            relationState.remainingBytes;
      };

  renderDiagnostic =
    arguments:
    (renderDiagnosticResult (
      arguments
      // {
        remaining =
          arguments.remaining
            or (arguments.options.maxRenderedDiagnostics or profiles.default.maxRenderedDiagnostics);
        remainingBytes =
          arguments.remainingBytes or (arguments.options.maxOutputBytes or profiles.default.maxOutputBytes);
      }
    )).text;

  selectRootIds = options: report: options.rootIds or report.roots;

  renderWith =
    profile: overrides: value:
    let
      report = reportLib.normalize value;
      options = normalizeOptions profile overrides;
      requested = selectRootIds options report;
      selected = internal.take options.maxDiagnostics requested;
      loadedSources = internal.mapAttrs (_: sourceRenderer.load options) report.sources;
      rootState =
        builtins.foldl'
          (
            state: id:
            if state.remaining <= 0 || state.remainingBytes <= 0 then
              state // { omitted = state.omitted + 1; }
            else
              let
                separatorBytes = if state.index == 0 then 0 else 2;
                rendered = renderDiagnosticResult {
                  inherit report options loadedSources;
                  id = internal.safeString "<invalid-root>" id;
                  inherit (state) remaining;
                  remainingBytes = internal.max 0 (state.remainingBytes - separatorBytes);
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
            remainingBytes = options.maxOutputBytes;
            index = 0;
            omitted = 0;
            rendered = [ ];
          }
          selected;
      omitted = builtins.length requested - builtins.length selected + rootState.omitted;
    in
    builtins.concatStringsSep "\n\n" (
      rootState.rendered
      ++ (if omitted > 0 then [ "... ${toString omitted} additional diagnostics omitted" ] else [ ])
    );

  default = renderWith profiles.default { };
  ascii = renderWith profiles.ascii { };
  narrated = renderWith profiles.narrated { };
  compact = renderWith profiles.compact { };

  custom = options: value: renderWith profiles.default options value;

  forThrowWith =
    overrides: value:
    let
      normalized = reportLib.normalize value;
      roots = reportLib.rootIdsBySeverity "error" normalized;
      requested = if builtins.isAttrs overrides then overrides else { };
    in
    renderWith profiles.default (
      requested
      // {
        throwStyle = true;
        rootIds = roots;
      }
    ) normalized;

  forThrow = forThrowWith { };

  forWarningWith =
    overrides:
    {
      includeAdvice ? false,
    }:
    value:
    let
      normalized = reportLib.normalize value;
      roots =
        reportLib.rootIdsBySeverity "warning" normalized
        ++ (if includeAdvice then reportLib.rootIdsBySeverity "advice" normalized else [ ]);
      requested = if builtins.isAttrs overrides then overrides else { };
    in
    renderWith profiles.default (
      requested
      // {
        throwStyle = true;
        rootIds = internal.unique roots;
      }
    ) normalized;

  forWarning = forWarningWith { };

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
  safeThrow = safeThrowWith { };
  safeWarningWith =
    overrides: options: value:
    safe (forWarningWith overrides options) value;
  safeWarning = safeWarningWith { };
in
{
  inherit
    ascii
    compact
    custom
    default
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
    safeWarning
    safeWarningWith
    ;
}
