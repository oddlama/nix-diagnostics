{ internal }:
let
  characters =
    charset:
    if charset == "ascii" then
      {
        arrow = "-->";
        bar = "|";
        marker = "|";
        underline = "^";
        bottom = "`----";
        range = "-";
      }
    else
      {
        arrow = "╭─▶";
        bar = "│";
        marker = "·";
        underline = "─";
        bottom = "╰────";
        range = "–";
      };

  # Walk the runs between tabs rather than every byte, so a line without tabs
  # costs nothing and a line with them costs one step per tab.
  expandTabs =
    requestedWidth: value:
    let
      segments = builtins.filter builtins.isString (builtins.split "\t" value);
      count = builtins.length segments;
      width = internal.max 1 requestedWidth;
      expanded =
        builtins.foldl'
          (
            state: index:
            let
              segment = builtins.elemAt segments index;
              column = state.column + builtins.stringLength segment;
              remainder = column - (column / width) * width;
              padding = if index == count - 1 then 0 else width - remainder;
            in
            {
              column = column + padding;
              text = state.text + segment + internal.repeat padding " ";
            }
          )
          {
            column = 0;
            text = "";
          }
          (builtins.genList (index: index) count);
    in
    if count <= 1 then value else expanded.text;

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

in
{
  inherit
    characters
    locationText
    prepareLine
    truncateText
    ;
}
