{ internal }:
let
  ansi = import ./ansi.nix;
  data = import ./source-data.nix { inherit internal; };
  text = import ./source-text.nix { inherit internal; };
  layout = import ./source-layout.nix {
    inherit
      ansi
      data
      internal
      text
      ;
  };
  inherit (data)
    load
    resolveSpan
    resolveSpanLoaded
    unavailableNote
    ;
  inherit (text)
    characters
    locationText
    prepareLine
    truncateText
    ;

  renderGraphical =
    {
      report,
      label,
      options,
      loadedSources ? { },
    }:
    let
      sourceId = label.source or "<missing-source>";
      source =
        report.sources.${sourceId} or {
          name = sourceId;
          snippets = "location-only";
          content = null;
          origin = {
            kind = "virtual";
          };
        };
      snippetAllowed =
        options.snippets
        && (source.snippets or "allow") == "allow"
        && (label.snippets or "inherit") != "location-only";
      loaded =
        if snippetAllowed then
          loadedSources.${sourceId} or (load options source)
        else
          {
            available = false;
            content = null;
            lines = [ ];
            rawLines = [ ];
            reason = null;
          };
      location = resolveSpanLoaded loaded (label.span or { });
      rawLocation = resolveSpan null (label.span or { });
      effectiveLocation = if location != null then location else rawLocation;
      chars = characters options.charset;
      paint = ansi.style options;
      labelPaint = if label.primary or false then paint.primary else paint.secondary;
      header = "  ${paint.gutter chars.arrow} ${
          paint.location (locationText options source effectiveLocation (label.span or { }))
        }";
      rawMessage = truncateText options (label.message or null);
      message = if rawMessage == null then null else labelPaint rawMessage;
      inherit (loaded) lines;
      start = if effectiveLocation == null then null else effectiveLocation.start;
      validLine =
        loaded.available
        && location != null
        && location.valid
        && start != null
        && start.line >= 1
        && start.line <= builtins.length lines;
    in
    if !validLine then
      let
        sourceNote =
          if !snippetAllowed then
            null
          else if !loaded.available then
            unavailableNote loaded
          else
            "source span is out of bounds; location only";
      in
      header
      + (if message == null then "" else "\n     = ${message}")
      + (if sourceNote == null then "" else "\n${paint.note "     = ${sourceNote}"}")
    else
      let
        requestedStart = internal.max 1 (start.line - options.contextLines);
        requestedEnd = internal.min (builtins.length lines) (start.line + options.contextLines);
        selectedCount = internal.min options.maxSourceLines (requestedEnd - requestedStart + 1);
        earliestStart = internal.max 1 (start.line - selectedCount + 1);
        latestStart = internal.min start.line (builtins.length lines - selectedCount + 1);
        contextStart = internal.min latestStart (internal.max earliestStart requestedStart);
        selectedLines = internal.sublist (contextStart - 1) selectedCount lines;
        renderedEnd = contextStart + builtins.length selectedLines - 1;
        lineWidth = internal.decimalWidth renderedEnd;
        contentWidth = internal.max 16 (options.width - lineWidth - 3);
        lineOptions = options // {
          maxLineBytes = internal.min options.maxLineBytes contentWidth;
        };
        inherit (effectiveLocation) end;
        requestedLength =
          if end != null && end.line == start.line then internal.max 1 (end.column - start.column) else 1;
        underlineLength = internal.min lineOptions.maxLineBytes (
          internal.min options.maxUnderline requestedLength
        );
        continuation = effectiveLocation.end != null && effectiveLocation.end.line != start.line;
        omittedBefore = contextStart - requestedStart;
        omittedAfter = requestedEnd - renderedEnd;
        omittedRow =
          count:
          paint.note "${internal.repeat lineWidth " "} ${chars.marker} ... ${toString count} source lines omitted ...";
        sourceRows =
          internal.concatMap
            (
              indexed:
              let
                number = contextStart + indexed.index;
                prepared = prepareLine lineOptions (
                  if number == start.line then start.column - 1 else 0
                ) indexed.value;
                sourceRow = "${paint.gutter (internal.padLeft lineWidth (toString number))} ${paint.gutter chars.bar} ${prepared.text}";
                markerRow =
                  if number == start.line then
                    [
                      "${internal.repeat lineWidth " "} ${paint.gutter chars.marker} ${internal.repeat prepared.focus " "}${labelPaint (internal.repeat underlineLength chars.underline)}${
                        if message == null then "" else " ${message}"
                      }${
                        if continuation then
                          labelPaint " (continues to line ${toString effectiveLocation.end.line})"
                        else
                          ""
                      }"
                    ]
                  else
                    [ ];
              in
              [ sourceRow ] ++ markerRow
            )
            (
              builtins.genList (index: {
                inherit index;
                value = builtins.elemAt selectedLines index;
              }) (builtins.length selectedLines)
            );
      in
      builtins.concatStringsSep "\n" (
        [
          header
          "${internal.repeat lineWidth " "} ${paint.gutter chars.bar}"
        ]
        ++ (if omittedBefore > 0 then [ (omittedRow omittedBefore) ] else [ ])
        ++ sourceRows
        ++ (if omittedAfter > 0 then [ (omittedRow omittedAfter) ] else [ ])
        ++ [ "${internal.repeat lineWidth " "} ${paint.gutter chars.bottom}" ]
      );

  renderNarrated =
    {
      report,
      label,
      options,
      loadedSources ? { },
    }:
    let
      sourceId = label.source or "<missing-source>";
      source =
        report.sources.${sourceId} or {
          name = sourceId;
          snippets = "location-only";
          content = null;
          origin = {
            kind = "virtual";
          };
        };
      snippetAllowed =
        options.snippets
        && (source.snippets or "allow") == "allow"
        && (label.snippets or "inherit") != "location-only";
      loaded =
        if snippetAllowed then
          loadedSources.${sourceId} or (load options source)
        else
          {
            available = false;
            content = null;
            lines = [ ];
            rawLines = [ ];
            reason = null;
          };
      location = resolveSpanLoaded loaded (label.span or { });
      rawLocation = resolveSpan null (label.span or { });
      effective = if location != null then location else rawLocation;
      paint = ansi.style options;
      labelPaint = if label.primary or false then paint.primary else paint.secondary;
      start = if effective == null then null else effective.start;
      inherit (loaded) lines;
      hasLine =
        start != null
        && loaded.available
        && location != null
        && location.valid
        && start.line >= 1
        && start.line <= builtins.length lines;
    in
    "At ${paint.location (locationText options source effective (label.span or { }))}"
    + (
      if hasLine then
        "\nSource line ${toString start.line}: ${
          (prepareLine options 0 (builtins.elemAt lines (start.line - 1))).text
        }"
      else
        ""
    )
    + (
      if !snippetAllowed || hasLine then
        ""
      else if !loaded.available then
        "\n${paint.note "Source: ${unavailableNote loaded}"}"
      else
        "\n${paint.note "Source: source span is out of bounds; location only"}"
    )
    + (
      let
        message = truncateText options (label.message or null);
      in
      if message == null then "" else "\n${labelPaint "Label: ${message}"}"
    );

  renderCompact =
    {
      report,
      label,
      options,
      ...
    }:
    let
      sourceId = label.source or "<missing-source>";
      source = report.sources.${sourceId} or { name = sourceId; };
      location = resolveSpan null (label.span or { });
      paint = ansi.style options;
      labelPaint = if label.primary or false then paint.primary else paint.secondary;
    in
    "at ${paint.location (locationText options source location (label.span or { }))}"
    + (
      let
        message = truncateText options (label.message or null);
      in
      if message == null then "" else ": ${labelPaint message}"
    );

  render =
    arguments:
    if arguments.options.mode == "narrated" then
      renderNarrated arguments
    else if arguments.options.mode == "compact" || !arguments.options.snippets then
      renderCompact arguments
    else
      renderGraphical arguments;

  renderMany =
    {
      report,
      labels,
      options,
      loadedSources ? { },
    }:
    let
      renderOne =
        label:
        let
          attempted = internal.forceTry (render {
            inherit
              label
              loadedSources
              options
              report
              ;
          });
        in
        if attempted.success then attempted.value else "  --> <source>\n     = label rendering unavailable";
      grouped =
        builtins.foldl'
          (
            state: label:
            let
              safeLabel = internal.safeAttrs { } label;
              sourceId = internal.safeString "<missing-source>" (safeLabel.source or "<missing-source>");
            in
            if builtins.hasAttr sourceId state.bySource then
              state
              // {
                bySource = state.bySource // {
                  "${sourceId}" = state.bySource.${sourceId} ++ [ label ];
                };
              }
            else
              {
                order = state.order ++ [ sourceId ];
                bySource = state.bySource // {
                  "${sourceId}" = [ label ];
                };
              }
          )
          {
            order = [ ];
            bySource = { };
          }
          labels;
      renderGroup =
        sourceId:
        let
          sourceLabels = grouped.bySource.${sourceId};
          attempted = internal.forceTry (
            layout.render {
              inherit
                loadedSources
                options
                report
                ;
              labels = sourceLabels;
            }
          );
        in
        if attempted.success && attempted.value != null then
          [ attempted.value ]
        else
          builtins.map renderOne sourceLabels;
    in
    if options.mode != "graphical" || !options.snippets then
      builtins.map renderOne labels
    else
      internal.concatMap renderGroup grouped.order;
in
{
  inherit
    load
    render
    renderMany
    resolveSpan
    ;
}
