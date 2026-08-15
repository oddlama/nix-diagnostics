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

  safeString =
    fallback: value:
    let
      attempted = attemptedValue value;
    in
    if attempted.success && isString attempted.value then attempted.value else fallback;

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

  jsonResult =
    depth: value:
    if depth > 64 then
      {
        valid = false;
        value = null;
      }
    else
      let
        attempted = builtins.tryEval value;
      in
      if !attempted.success then
        {
          valid = false;
          value = null;
        }
      else
        let
          evaluated = attempted.value;
          type = builtins.typeOf evaluated;
        in
        if
          builtins.elem type [
            "null"
            "bool"
            "int"
            "float"
            "string"
          ]
        then
          {
            valid = true;
            value = evaluated;
          }
        else if type == "list" then
          let
            results = map (jsonResult (depth + 1)) evaluated;
          in
          {
            valid = builtins.all (result: result.valid) results;
            value = map (result: result.value) results;
          }
        else if type == "set" then
          let
            results = mapAttrs (_: jsonResult (depth + 1)) evaluated;
          in
          {
            valid = builtins.all (result: result.valid) (attrValues results);
            value = mapAttrs (_: result: result.value) results;
          }
        else
          {
            valid = false;
            value = null;
          };

  jsonSafe =
    fallback: value:
    let
      result = jsonResult 0 value;
    in
    if result.valid then result.value else fallback;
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
    jsonSafe
    mapAttrs
    max
    min
    padLeft
    repeat
    safeBool
    safeId
    safeInt
    safeString
    splitLines
    splitLinesRaw
    stringsOnly
    sublist
    take
    unique
    ;
}
