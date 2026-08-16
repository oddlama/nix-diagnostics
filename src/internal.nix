let
  inherit (builtins)
    concatLists
    concatStringsSep
    elemAt
    filter
    foldl'
    genList
    isInt
    isList
    isString
    length
    map
    stringLength
    substring
    ;

  max = left: right: if left > right then left else right;
  min = left: right: if left < right then left else right;

  take =
    count: values:
    let
      actual = min count (length values);
    in
    genList (index: elemAt values index) actual;

  takeAtMost =
    count: values:
    if count <= 0 then
      {
        values = [ ];
        truncated = values != [ ];
      }
    else if values == [ ] then
      {
        values = [ ];
        truncated = false;
      }
    else
      let
        rest = takeAtMost (count - 1) (builtins.tail values);
      in
      {
        values = [ (builtins.head values) ] ++ rest.values;
        inherit (rest) truncated;
      };

  drop =
    count: values:
    let
      actual = min count (length values);
    in
    genList (index: elemAt values (actual + index)) (length values - actual);

  sublist =
    start: count: values:
    take count (drop start values);

  repeat = count: value: concatStringsSep "" (genList (_: value) (max 0 count));

  padLeft = width: value: repeat (width - stringLength value) " " + value;

  indent = prefix: value: concatStringsSep "\n" (map (line: prefix + line) (splitLines value));

  splitLinesRaw = value: filter isString (builtins.split "\n" value);

  stripCarriageReturn =
    value:
    let
      size = stringLength value;
    in
    if size > 0 && substring (size - 1) 1 value == "\r" then substring 0 (size - 1) value else value;

  splitLines = value: map stripCarriageReturn (splitLinesRaw value);

  concatMap = function: values: concatLists (map function values);

  unique =
    values:
    (foldl'
      (
        state: value:
        if builtins.hasAttr value state.seen then
          state
        else
          {
            seen = state.seen // {
              "${value}" = true;
            };
            values = state.values ++ [ value ];
          }
      )
      {
        seen = { };
        values = [ ];
      }
      values
    ).values;

  indexOf =
    needle: values:
    let
      result =
        foldl'
          (
            state: value:
            if state.found != null then
              state
            else if value == needle then
              state // { found = state.index; }
            else
              state // { index = state.index + 1; }
          )
          {
            index = 0;
            found = null;
          }
          values;
    in
    result.found;

  asList =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if !attempted.success || attempted.value == null then
      [ ]
    else if isList attempted.value then
      attempted.value
    else
      [ attempted.value ];

  stringsOnly =
    values:
    filter (
      value:
      let
        attempted = builtins.tryEval value;
      in
      attempted.success && isString attempted.value
    ) (asList values);

  attrValues = attrs: map (name: attrs.${name}) (builtins.attrNames attrs);

  mapAttrs =
    function: attrs:
    builtins.listToAttrs (
      map (name: {
        inherit name;
        value = function name attrs.${name};
      }) (builtins.attrNames attrs)
    );

  filterAttrs =
    predicate: attrs:
    builtins.listToAttrs (
      concatMap (
        name:
        if predicate name attrs.${name} then
          [
            {
              inherit name;
              value = attrs.${name};
            }
          ]
        else
          [ ]
      ) (builtins.attrNames attrs)
    );

  decimalWidth = number: stringLength (toString number);

  attemptedValue = value: builtins.tryEval value;

  c0Hex = [
    "01"
    "02"
    "03"
    "04"
    "05"
    "06"
    "07"
    "08"
    "09"
    "0a"
    "0b"
    "0c"
    "0d"
    "0e"
    "0f"
    "10"
    "11"
    "12"
    "13"
    "14"
    "15"
    "16"
    "17"
    "18"
    "19"
    "1a"
    "1b"
    "1c"
    "1d"
    "1e"
    "1f"
    "7f"
  ];
  c1Hex = [
    "80"
    "81"
    "82"
    "83"
    "84"
    "85"
    "86"
    "87"
    "88"
    "89"
    "8a"
    "8b"
    "8c"
    "8d"
    "8e"
    "8f"
    "90"
    "91"
    "92"
    "93"
    "94"
    "95"
    "96"
    "97"
    "98"
    "99"
    "9a"
    "9b"
    "9c"
    "9d"
    "9e"
    "9f"
  ];
  jsonCharacter = code: builtins.fromJSON ''"\u${code}"'';
  c0Characters = map (hex: jsonCharacter "00${hex}") c0Hex;
  c1Characters = map (hex: jsonCharacter "00${hex}") c1Hex;
  directionalControls = map jsonCharacter [
    "202a"
    "202b"
    "202c"
    "202d"
    "202e"
    "2066"
    "2067"
    "2068"
    "2069"
  ];
  unsafeDisplayCharacters = c0Characters ++ c1Characters ++ directionalControls;

  sanitizeSingleLine =
    value:
    builtins.replaceStrings unsafeDisplayCharacters (map (
      character:
      if character == "\n" then
        "\\n"
      else if character == "\r" then
        "\\r"
      else if character == "\t" then
        "\\t"
      else
        "?"
    ) unsafeDisplayCharacters) value;

  sanitizeSourceLine =
    value:
    builtins.replaceStrings unsafeDisplayCharacters (map (
      character: if character == "\t" then "\t" else "?"
    ) unsafeDisplayCharacters) value;

  isPrintableAscii = value: builtins.match "[ -~]*" value != null;

  safeAttrs =
    fallback: value:
    let
      attempted = attemptedValue value;
    in
    if attempted.success && builtins.isAttrs attempted.value then attempted.value else fallback;

  safeString =
    fallback: value:
    let
      attempted = attemptedValue value;
    in
    if attempted.success && isString attempted.value then attempted.value else fallback;

  truncateDisplay =
    maximum: fallback: value:
    let
      safe = sanitizeSingleLine (safeString fallback value);
      size = stringLength safe;
      candidate = substring 0 (max 0 (maximum - 3)) safe;
    in
    if size <= maximum then
      safe
    else if isPrintableAscii candidate then
      candidate + "..."
    else
      "<oversized text>";

  safeInt =
    fallback: value:
    let
      attempted = attemptedValue value;
    in
    if attempted.success && isInt attempted.value then attempted.value else fallback;

  safeBool =
    fallback: value:
    let
      attempted = attemptedValue value;
    in
    if attempted.success && builtins.isBool attempted.value then attempted.value else fallback;

  safeId =
    fallback: value:
    let
      safe = safeString null value;
    in
    if safe != null && safe != "" && stringLength safe <= 256 then safe else fallback;

  idsOnly =
    values:
    concatMap (
      value:
      let
        safe = safeId null value;
      in
      if safe == null then [ ] else [ safe ]
    ) (asList values);

  forceTry = value: builtins.tryEval (builtins.deepSeq value value);

  json = import ./internal/json.nix { inherit takeAtMost; };
  inherit (json) jsonLimits jsonSafe;
in
{
  inherit
    asList
    attrValues
    concatMap
    decimalWidth
    drop
    filterAttrs
    forceTry
    idsOnly
    indent
    indexOf
    isPrintableAscii
    jsonLimits
    jsonSafe
    mapAttrs
    max
    min
    padLeft
    repeat
    safeAttrs
    safeBool
    safeId
    safeInt
    safeString
    sanitizeSingleLine
    sanitizeSourceLine
    splitLines
    splitLinesRaw
    stringsOnly
    sublist
    take
    takeAtMost
    truncateDisplay
    unique
    ;
}
