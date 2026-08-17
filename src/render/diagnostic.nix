{
  internal,
  profiles,
  sourceRenderer,
}:
let
  ansi = import ./ansi.nix;
  suggestionRenderer = import ./suggestion.nix { inherit ansi internal; };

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
    options: noun: count:
    if count == 0 then
      [ ]
    else
      [ ((ansi.style options).note "  = note: ${toString count} additional ${noun} omitted") ];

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
      paint = ansi.style options;
      styledSeverity =
        if severity == "warning" then
          paint.warning severity
        else if severity == "advice" then
          paint.advice severity
        else
          paint.error severity;
      codeSuffix = if code == "" then "" else paint.code "[${code}]";
    in
    if options.throwStyle && topLevel then
      "${if code == "" then "" else "${paint.code "[${code}]"} "}${paint.bold message}"
    else
      "${styledSeverity}${codeSuffix}: ${paint.bold message}";

  renderText =
    options: kind: value:
    let
      text = "  = ${kind}: ${truncateText options "invalid ${kind}" value}";
      paint = ansi.style options;
    in
    if kind == "help" then
      paint.help text
    else if kind == "context" then
      paint.context text
    else
      paint.note text;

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
      limitMarker = "... diagnostic output byte limit reached";
      # Nothing may be emitted that the remaining budget does not cover, not
      # even the marker explaining why output stopped.
      fitText =
        requestedText:
        if builtins.stringLength requestedText <= remainingBytes then
          requestedText
        else if builtins.stringLength limitMarker <= remainingBytes then
          limitMarker
        else
          "";
      leaf =
        requestedText:
        let
          text = fitText requestedText;
          fits = text == requestedText;
        in
        {
          inherit text;
          remaining = internal.max 0 (remaining - 1);
          remainingBytes = if fits then remainingBytes - builtins.stringLength text else 0;
        };
    in
    if remaining <= 0 then
      {
        text = fitText "... diagnostic rendering limit reached";
        remaining = 0;
        inherit remainingBytes;
      }
    else if remainingBytes <= 0 then
      {
        text = "";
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
        renderedLabels = internal.forceTry (
          sourceRenderer.renderMany {
            inherit report options loadedSources;
            labels = boundedLabels.selected;
          }
        );
        labels =
          if renderedLabels.success then
            renderedLabels.value
          else
            builtins.map (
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
            [
              ((ansi.style options).url "  = more information: ${truncateText options "invalid URL" safeUrl}")
            ];
        boundedSuggestions = bound options.maxSuggestionsPerDiagnostic (diagnostic.suggestions or [ ]);
        suggestions = builtins.map (
          suggestion:
          suggestionRenderer.render {
            inherit
              loadedSources
              options
              report
              suggestion
              ;
          }
        ) boundedSuggestions.selected;
        boundedContexts = bound options.maxContextsPerDiagnostic (diagnostic.context or [ ]);
        contexts = internal.concatMap (
          value:
          let
            direct = internal.safeString null value;
            attrs = internal.safeAttrs { } value;
            message = if direct != null then direct else internal.safeString null (attrs.message or null);
            # A frame may carry its own source/span or borrow a label's, and
            # either is worth showing even when the frame has no message.
            label = internal.safeAttrs { } (attrs.label or { });
            reference =
              if direct != null then
                null
              else if attrs ? source then
                {
                  inherit (attrs) source;
                  span = attrs.span or { };
                }
              else if attrs ? label && label ? source then
                {
                  inherit (label) source;
                  span = label.span or { };
                }
              else
                null;
            location =
              if reference == null then
                null
              else
                sourceRenderer.locationOf {
                  inherit
                    loadedSources
                    options
                    report
                    ;
                  inherit (reference) source span;
                };
            described =
              if message != null && location != null then
                "${message} (${location})"
              else if message != null then
                message
              else if location != null then
                "at ${location}"
              else
                null;
          in
          if described == null then [ ] else [ (renderText options "context" described) ]
        ) boundedContexts.selected;
        boundedCauses = bound options.maxRelationsPerDiagnostic (diagnostic.causes or [ ]);
        remainingRelations = options.maxRelationsPerDiagnostic - builtins.length boundedCauses.selected;
        boundedRelated = bound remainingRelations (diagnostic.related or [ ]);
        relationItems =
          builtins.map (id: {
            heading = "caused by:";
            kind = "cause";
            inherit id;
          }) boundedCauses.selected
          ++ builtins.map (id: {
            heading = "related:";
            kind = "related";
            inherit id;
          }) boundedRelated.selected;
        baseLines = [
          (headline options topLevel diagnostic)
        ]
        ++ labels
        ++ omission options "labels" boundedLabels.omitted
        ++ contexts
        ++ omission options "context entries" boundedContexts.omitted
        ++ notes
        ++ omission options "notes" boundedNotes.omitted
        ++ help
        ++ omission options "help entries" boundedHelp.omitted
        ++ url
        ++ suggestions
        ++ omission options "suggestions" boundedSuggestions.omitted;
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
                  relationText = "${
                    (ansi.style options).${relation.kind} relation.heading
                  }\n${internal.indent "  " nested.text}";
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
        omittedLines = omission options "relations" omittedRelations;
        omittedText = builtins.concatStringsSep "\n" omittedLines;
        omissionBytes = if omittedLines == [ ] then 0 else builtins.stringLength omittedText + 1;
        includeOmission = omissionBytes <= relationState.remainingBytes;
        text =
          if !baseFits then
            fitText "... diagnostic omitted by output byte limit"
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
