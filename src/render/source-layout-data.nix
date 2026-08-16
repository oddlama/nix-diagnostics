{ internal, data }:
let
  chunks =
    size: values:
    if values == [ ] then
      [ ]
    else
      [ (internal.take size values) ] ++ chunks size (internal.drop size values);

  railCharacters =
    charset:
    if charset == "ascii" then
      {
        primary = {
          single = "!";
          start = "!";
          middle = "!";
          end = "!";
          underline = "^";
        };
        secondary = {
          single = ":";
          start = "+";
          middle = "|";
          end = "+";
          underline = "-";
        };
      }
    else
      {
        primary = {
          single = "●";
          start = "┏";
          middle = "┃";
          end = "┗";
          underline = "━";
        };
        secondary = {
          single = "•";
          start = "╭";
          middle = "│";
          end = "╰";
          underline = "─";
        };
      };

  selectLines =
    maximum: first: last: anchorFirst: anchorLast:
    let
      count = last - first + 1;
      spanCount = anchorLast - anchorFirst + 1;
      omitted =
        omittedStart: omittedEnd:
        if omittedEnd < omittedStart then
          [ ]
        else
          [
            {
              omitted = omittedEnd - omittedStart + 1;
              inherit omittedStart omittedEnd;
            }
          ];
      lineRange = start: size: builtins.genList (index: { line = start + index; }) size;
    in
    if count <= maximum then
      lineRange first count
    else if spanCount >= maximum then
      let
        headCount = (maximum + 1) / 2;
        tailCount = maximum - headCount;
      in
      omitted first (anchorFirst - 1)
      ++ lineRange anchorFirst headCount
      ++ omitted (anchorFirst + headCount) (anchorLast - tailCount)
      ++ lineRange (anchorLast - tailCount + 1) tailCount
      ++ omitted (anchorLast + 1) last
    else
      let
        remaining = maximum - spanCount;
        availableBefore = anchorFirst - first;
        availableAfter = last - anchorLast;
        requestedBefore = (remaining + 1) / 2;
        before = internal.min availableBefore requestedBefore;
        after = internal.min availableAfter (remaining - before);
        spare = remaining - before - after;
        extraBefore = internal.min (availableBefore - before) spare;
        extraAfter = internal.min (availableAfter - after) (spare - extraBefore);
        selectedFirst = anchorFirst - before - extraBefore;
        selectedLast = anchorLast + after + extraAfter;
      in
      omitted first (selectedFirst - 1)
      ++ lineRange selectedFirst (selectedLast - selectedFirst + 1)
      ++ omitted (selectedLast + 1) last;

  makeInfo =
    loaded: index: label:
    let
      location = data.resolveSpanLoaded loaded (label.span or { });
      start = if location == null then null else location.start;
      rawEnd = if location == null then null else location.end;
      adjustedEnd =
        if start == null || rawEnd == null then
          start
        else if rawEnd.line > start.line && rawEnd.column == 1 then
          {
            line = rawEnd.line - 1;
            column = builtins.stringLength (builtins.elemAt loaded.lines (rawEnd.line - 2)) + 1;
          }
        else
          rawEnd;
      valid =
        loaded.available
        && location != null
        && location.valid
        && start != null
        && adjustedEnd != null
        && start.line >= 1
        && adjustedEnd.line >= start.line
        && adjustedEnd.line <= builtins.length loaded.lines;
    in
    {
      inherit
        adjustedEnd
        index
        label
        location
        start
        valid
        ;
      primary = label.primary or false;
    };

  before =
    left: right:
    left.start.line < right.start.line
    || (left.start.line == right.start.line && left.start.column < right.start.column)
    || (
      left.start.line == right.start.line
      && left.start.column == right.start.column
      && left.primary
      && !right.primary
    );

  makeWindows =
    options: lineCount: infos:
    let
      add =
        state: info:
        let
          infoStart = internal.max 1 (info.start.line - options.contextLines);
          infoEnd = internal.min lineCount (info.adjustedEnd.line + options.contextLines);
          fresh = {
            start = infoStart;
            end = infoEnd;
            labels = [ info ];
          };
          mergedEnd = if state.current == null then infoEnd else internal.max state.current.end infoEnd;
          canMerge =
            state.current != null
            && infoStart <= state.current.end + 1
            && mergedEnd - state.current.start + 1 <= options.maxSourceLines;
        in
        if state.current == null then
          state // { current = fresh; }
        else if canMerge then
          state
          // {
            current = state.current // {
              end = mergedEnd;
              labels = state.current.labels ++ [ info ];
            };
          }
        else
          {
            completed = state.completed ++ [ state.current ];
            current = fresh;
          };
      folded = builtins.foldl' add {
        completed = [ ];
        current = null;
      } infos;
      windows = folded.completed ++ (if folded.current == null then [ ] else [ folded.current ]);
    in
    internal.concatMap (
      window: builtins.map (labels: window // { inherit labels; }) (chunks 8 window.labels)
    ) windows;
in
{
  inherit
    before
    makeInfo
    makeWindows
    railCharacters
    selectLines
    ;
}
