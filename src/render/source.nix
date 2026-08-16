{ internal }:
let
  load =
    options: source:
    let
      embedded = internal.safeString null (source.content or null);
      origin = source.origin or { };
      path = internal.safeString null (origin.path or null);
      fileLoadingAllowed = options.sourceLoading == "declared-files";
      attempted =
        if embedded != null then
          {
            success = true;
            value = embedded;
            reason = null;
          }
        else if path != null && fileLoadingAllowed && builtins.pathExists path then
          internal.forceTry (builtins.readFile path)
          // {
            reason = "unavailable";
          }
        else
          {
            success = false;
            value = null;
            reason = if path != null && !fileLoadingAllowed then "loading-disabled" else "unavailable";
          };
      expectedHash = internal.safeString null (source.hash or null);
      actualHash =
        if attempted.success && builtins.isString attempted.value then
          builtins.hashString "sha256" attempted.value
        else
          null;
      stale = expectedHash != null && actualHash != null && expectedHash != actualHash;
    in
    if attempted.success && builtins.isString attempted.value && !stale then
      {
        available = true;
        content = attempted.value;
        lines = internal.splitLines attempted.value;
        rawLines = internal.splitLinesRaw attempted.value;
        reason = null;
      }
    else
      {
        available = false;
        content = null;
        lines = [ ];
        rawLines = [ ];
        reason = if stale then "hash-mismatch" else attempted.reason;
      };

  unavailableNote =
    loaded:
    if loaded.reason == "hash-mismatch" then
      "source hash mismatch; location only"
    else if loaded.reason == "loading-disabled" then
      "file source loading disabled; location only"
    else
      "source unavailable; location only";

  byteLocation =
    rawLines: offset:
    let
      folded =
        builtins.foldl'
          (state: text: {
            offset = state.offset + builtins.stringLength text + 1;
            line = state.line + 1;
            entries = state.entries ++ [
              {
                inherit (state) offset line;
                length = builtins.stringLength text;
              }
            ];
          })
          {
            offset = 0;
            line = 1;
            entries = [ ];
          }
          rawLines;
      inherit (folded) entries;
      matches = builtins.filter (
        entry: offset >= entry.offset && offset <= entry.offset + entry.length
      ) entries;
      selected = if matches == [ ] then null else builtins.head matches;
    in
    if selected == null then
      null
    else
      {
        inherit (selected) line;
        column = offset - selected.offset + 1;
      };

  positionInBounds =
    lines: position:
    position != null
    && position.line >= 1
    && position.line <= builtins.length lines
    && position.column >= 1
    && position.column <= builtins.stringLength (builtins.elemAt lines (position.line - 1)) + 1;

  resolveSpanLoaded =
    loaded: value:
    let
      inherit (loaded) content;
    in
    if !builtins.isAttrs value then
      null
    else if (value.encoding or null) == "line-column" then
      let
        rawStart =
          value.start or {
            line = 1;
            column = 1;
          };
        start = {
          line = internal.safeInt 1 (rawStart.line or 1);
          column = internal.safeInt 1 (rawStart.column or 1);
        };
        rawEnd = value.end or null;
        end =
          if rawEnd == null then
            null
          else
            {
              line = internal.safeInt 1 (rawEnd.line or 1);
              column = internal.safeInt 1 (rawEnd.column or 1);
            };
        inherit (loaded) lines;
        ordered =
          end == null || end.line > start.line || (end.line == start.line && end.column >= start.column);
        valid =
          if content == null then
            null
          else
            positionInBounds lines start && (end == null || positionInBounds lines end) && ordered;
      in
      {
        inherit start end valid;
      }
    else if (value.encoding or null) == "utf8-bytes" && content != null then
      let
        offset = internal.safeInt 0 (value.offset or 0);
        size = internal.safeInt 0 (value.length or 0);
        contentSize = builtins.stringLength content;
        valid = offset >= 0 && size >= 0 && offset <= contentSize && size <= contentSize - offset;
      in
      {
        start = if valid then byteLocation loaded.rawLines offset else null;
        end = if valid then byteLocation loaded.rawLines (offset + size) else null;
        inherit valid;
      }
    else
      null;

  resolveSpan =
    content: value:
    resolveSpanLoaded {
      inherit content;
      lines = if content == null then [ ] else internal.splitLines content;
      rawLines = if content == null then [ ] else internal.splitLinesRaw content;
    } value;

  characters =
    charset:
    if charset == "ascii" then
      {
        arrow = "-->";
        bar = "|";
        marker = "|";
        underline = "^";
        bottom = "`----";
      }
    else
      {
        arrow = "╭─▶";
        bar = "│";
        marker = "·";
        underline = "─";
        bottom = "╰────";
      };

  expandTabs =
    requestedWidth: value:
    let
      width = internal.max 1 requestedWidth;
      bytes = builtins.genList (index: builtins.substring index 1 value) (builtins.stringLength value);
      expanded =
        builtins.foldl'
          (
            state: byte:
            if byte == "\t" then
              let
                remainder = state.column - (state.column / width) * width;
                count = width - remainder;
              in
              {
                column = state.column + count;
                text = state.text + internal.repeat count " ";
              }
            else
              {
                column = state.column + 1;
                text = state.text + byte;
              }
          )
          {
            column = 0;
            text = "";
          }
          bytes;
    in
    expanded.text;

  clipLine =
    maximum: focus: value:
    let
      size = builtins.stringLength value;
      payload = internal.max 1 (maximum - 6);
      latestStart = internal.max 0 (size - payload);
      desiredStart = internal.max 0 (focus - payload / 2);
      start = internal.min latestStart desiredStart;
      hasPrefix = start > 0;
      available = internal.min payload (size - start);
      hasSuffix = start + available < size;
      prefix = if hasPrefix then "..." else "";
      suffix = if hasSuffix then "..." else "";
      relativeFocus = internal.min available (internal.max 0 (focus - start));
    in
    if size <= maximum then
      {
        text = value;
        focus = internal.min size (internal.max 0 focus);
      }
    else
      {
        text = prefix + builtins.substring start available value + suffix;
        focus = builtins.stringLength prefix + relativeFocus;
      };

  prepareLine =
    options: focus: value:
    let
      sanitized = internal.sanitizeSourceLine value;
      ascii = internal.isPrintableAscii (builtins.replaceStrings [ "\t" ] [ " " ] sanitized);
      size = builtins.stringLength sanitized;
      raw =
        if size <= options.maxLineBytes then
          {
            text = sanitized;
            focus = internal.min size (internal.max 0 focus);
          }
        else if ascii then
          clipLine options.maxLineBytes focus sanitized
        else
          {
            text = "<oversized non-ASCII source line omitted>";
            focus = 0;
          };
      visualFocus =
        if ascii then
          builtins.stringLength (expandTabs options.tabWidth (builtins.substring 0 raw.focus raw.text))
        else
          raw.focus;
      expanded = expandTabs options.tabWidth raw.text;
    in
    if builtins.stringLength expanded <= options.maxLineBytes then
      {
        text = expanded;
        focus = internal.min (builtins.stringLength expanded) visualFocus;
      }
    else if ascii then
      clipLine options.maxLineBytes visualFocus expanded
    else
      {
        text = "<oversized non-ASCII source line omitted>";
        focus = 0;
      };

  truncateText =
    options: value:
    let
      safe = internal.safeString null value;
    in
    if safe == null then null else internal.truncateDisplay options.maxTextBytes "" safe;

  locationText =
    options: source: location: span:
    let
      name = internal.truncateDisplay options.maxTextBytes "<source>" (source.name or "<source>");
      byteSpan =
        builtins.isAttrs span && internal.safeString null (span.encoding or null) == "utf8-bytes";
      offset = internal.max 0 (internal.safeInt 0 (span.offset or 0));
      length = internal.max 0 (internal.safeInt 0 (span.length or 0));
    in
    if location != null && location.start != null then
      "${name}:${toString location.start.line}:${toString location.start.column}"
    else if byteSpan then
      "${name}:byte ${toString offset}+${toString length}"
    else
      name;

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
      header = "  ${chars.arrow} ${locationText options source effectiveLocation (label.span or { })}";
      message = truncateText options (label.message or null);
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
      + (if sourceNote == null then "" else "\n     = ${sourceNote}")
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
        inherit (effectiveLocation) end;
        requestedLength =
          if end != null && end.line == start.line then internal.max 1 (end.column - start.column) else 1;
        underlineLength = internal.min options.maxUnderline requestedLength;
        continuation = effectiveLocation.end != null && effectiveLocation.end.line != start.line;
        omittedBefore = contextStart - requestedStart;
        omittedAfter = requestedEnd - renderedEnd;
        omittedRow =
          count:
          "${internal.repeat lineWidth " "} ${chars.marker} ... ${toString count} source lines omitted ...";
        sourceRows =
          internal.concatMap
            (
              indexed:
              let
                number = contextStart + indexed.index;
                prepared = prepareLine options (if number == start.line then start.column - 1 else 0) indexed.value;
                sourceRow = "${internal.padLeft lineWidth (toString number)} ${chars.bar} ${prepared.text}";
                markerRow =
                  if number == start.line then
                    [
                      "${internal.repeat lineWidth " "} ${chars.marker} ${internal.repeat prepared.focus " "}${internal.repeat underlineLength chars.underline}${
                        if message == null then "" else " ${message}"
                      }${if continuation then " (continues to line ${toString effectiveLocation.end.line})" else ""}"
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
          "${internal.repeat lineWidth " "} ${chars.bar}"
        ]
        ++ (if omittedBefore > 0 then [ (omittedRow omittedBefore) ] else [ ])
        ++ sourceRows
        ++ (if omittedAfter > 0 then [ (omittedRow omittedAfter) ] else [ ])
        ++ [ "${internal.repeat lineWidth " "} ${chars.bottom}" ]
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
    "At ${locationText options source effective (label.span or { })}"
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
        "\nSource: ${unavailableNote loaded}"
      else
        "\nSource: source span is out of bounds; location only"
    )
    + (
      let
        message = truncateText options (label.message or null);
      in
      if message == null then "" else "\nLabel: ${message}"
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
    in
    "at ${locationText options source location (label.span or { })}"
    + (
      let
        message = truncateText options (label.message or null);
      in
      if message == null then "" else ": ${message}"
    );

  render =
    arguments:
    if arguments.options.mode == "narrated" then
      renderNarrated arguments
    else if arguments.options.mode == "compact" || !arguments.options.snippets then
      renderCompact arguments
    else
      renderGraphical arguments;
in
{
  inherit load render resolveSpan;
}
