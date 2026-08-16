{
  internal,
  profiles,
  sourceRenderer,
}:
let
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

in
{
  inherit
    renderDiagnostic
    renderDiagnosticResult
    ;
}
