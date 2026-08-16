{
  internal,
  ansi,
  data,
  text,
}:
let
  layoutData = import ./source-layout-data.nix { inherit data internal; };
  inherit (layoutData)
    before
    makeInfo
    makeWindows
    railCharacters
    selectLines
    ;

  labelPaint = paint: info: if info.primary then paint.primary else paint.secondary;

  render =
    {
      report,
      labels,
      options,
      loadedSources ? { },
    }:
    let
      firstLabel = builtins.head labels;
      sourceId = internal.safeString "<missing-source>" (firstLabel.source or "<missing-source>");
      source =
        report.sources.${sourceId} or {
          name = sourceId;
          snippets = "location-only";
          content = null;
          origin.kind = "virtual";
        };
      snippetsAllowed =
        options.snippets
        && (source.snippets or "allow") == "allow"
        && builtins.all (label: (label.snippets or "inherit") != "location-only") labels;
      loaded =
        if snippetsAllowed then
          loadedSources.${sourceId} or (data.load options source)
        else
          {
            available = false;
            content = null;
            lines = [ ];
            rawLines = [ ];
            reason = null;
          };
      infos = builtins.genList (index: makeInfo loaded index (builtins.elemAt labels index)) (
        builtins.length labels
      );
      allValid = snippetsAllowed && labels != [ ] && builtins.all (info: info.valid) infos;
      needsLayout =
        allValid
        && (
          builtins.length labels > 1 || builtins.any (info: info.adjustedEnd.line > info.start.line) infos
        );
      valid = allValid && needsLayout;
      sorted = if valid then builtins.sort before infos else [ ];
      paint = ansi.style options;
      chars = text.characters options.charset;
      rails = railCharacters options.charset;
      windows = if valid then makeWindows options (builtins.length loaded.lines) sorted else [ ];

      renderWindow =
        window:
        let
          windowLabels = builtins.genList (
            index: (builtins.elemAt window.labels index) // { rail = index; }
          ) (builtins.length window.labels);
          railWidth = builtins.length windowLabels;
          lineWidth = internal.decimalWidth window.end;
          contentWidth = internal.max 16 (options.width - lineWidth - railWidth - 4);
          lineOptions = options // {
            maxLineBytes = internal.min options.maxLineBytes contentWidth;
          };
          firstInfo = builtins.head windowLabels;
          inherit (firstInfo) location;
          header = "  ${paint.gutter chars.arrow} ${
              paint.location (text.locationText options source location (firstInfo.label.span or { }))
            }";

          activeAt = line: info: line >= info.start.line && line <= info.adjustedEnd.line;
          railFor =
            line: info:
            if !activeAt line info then
              " "
            else
              let
                rail = if info.primary then rails.primary else rails.secondary;
                character =
                  if info.start.line == info.adjustedEnd.line then
                    rail.single
                  else if line == info.start.line then
                    rail.start
                  else if line == info.adjustedEnd.line then
                    rail.end
                  else
                    rail.middle;
              in
              (labelPaint paint info) character;
          railText = line: builtins.concatStringsSep "" (builtins.map (railFor line) windowLabels);
          continuationRails =
            first: last:
            builtins.concatStringsSep "" (
              builtins.map (
                info:
                if info.start.line <= first && info.adjustedEnd.line >= last then
                  (labelPaint paint info) (if info.primary then rails.primary.middle else rails.secondary.middle)
                else
                  " "
              ) windowLabels
            );
          markerRails =
            line: selected:
            builtins.concatStringsSep "" (
              builtins.map (
                info:
                if info.rail == selected.rail then
                  (labelPaint paint info) (if info.primary then rails.primary.middle else rails.secondary.middle)
                else
                  railFor line info
              ) windowLabels
            );

          renderMarker =
            line: rawLine: info:
            let
              prepared = text.prepareLine lineOptions (info.start.column - 1) rawLine;
              sameLine = info.start.line == info.adjustedEnd.line;
              requestedLength =
                if sameLine then
                  internal.max 1 (info.adjustedEnd.column - info.start.column)
                else
                  internal.max 1 (builtins.stringLength rawLine - info.start.column + 1);
              availableLength = internal.max 1 (builtins.stringLength prepared.text - prepared.focus);
              underlineLength = internal.min availableLength (internal.min options.maxUnderline requestedLength);
              rawMessage = text.truncateText options (info.label.message or null);
              message = if rawMessage == null then null else (labelPaint paint info) rawMessage;
              range =
                if sameLine then
                  ""
                else
                  (labelPaint paint info) " (spans lines ${toString info.start.line}–${toString info.adjustedEnd.line})";
            in
            "${internal.repeat lineWidth " "} ${paint.gutter chars.marker} ${markerRails line info} ${internal.repeat prepared.focus " "}${
              (labelPaint paint info) (
                internal.repeat underlineLength (
                  if info.primary then rails.primary.underline else rails.secondary.underline
                )
              )
            }${if message == null then "" else " ${message}"}${range}";

          renderEntry =
            entry:
            if entry ? omitted then
              let
                continuation = continuationRails entry.omittedStart entry.omittedEnd;
              in
              [
                (
                  (paint.note "${internal.repeat lineWidth " "} ${chars.marker}")
                  + " ${continuation} ... ${toString entry.omitted} source lines omitted ..."
                )
              ]
            else
              let
                inherit (entry) line;
                rawLine = builtins.elemAt loaded.lines (line - 1);
                starting = builtins.filter (info: info.start.line == line) windowLabels;
                focus = if starting == [ ] then 0 else (builtins.head starting).start.column - 1;
                prepared = text.prepareLine lineOptions focus rawLine;
                sourceRow = "${paint.gutter (internal.padLeft lineWidth (toString line))} ${paint.gutter chars.bar} ${railText line} ${prepared.text}";
              in
              [ sourceRow ] ++ builtins.map (renderMarker line rawLine) starting;

          anchorFirst = builtins.foldl' (
            value: info: internal.min value info.start.line
          ) window.end windowLabels;
          anchorLast = builtins.foldl' (
            value: info: internal.max value info.adjustedEnd.line
          ) window.start windowLabels;
          entries = selectLines options.maxSourceLines window.start window.end anchorFirst anchorLast;
          rows = internal.concatMap renderEntry entries;
        in
        builtins.concatStringsSep "\n" (
          [
            header
            "${internal.repeat lineWidth " "} ${paint.gutter chars.bar} ${internal.repeat railWidth " "}"
          ]
          ++ rows
          ++ [ "${internal.repeat lineWidth " "} ${paint.gutter chars.bottom}" ]
        );

      startLinesFit =
        if !valid then
          false
        else
          builtins.all (
            info:
            let
              rawLine = builtins.elemAt loaded.lines (info.start.line - 1);
              maximum = internal.max 16 (options.width - internal.decimalWidth info.adjustedEnd.line - 12);
            in
            builtins.stringLength rawLine <= maximum
          ) sorted;
    in
    if !valid || !startLinesFit then
      null
    else
      builtins.concatStringsSep "\n" (builtins.map renderWindow windows);
in
{
  inherit render;
}
