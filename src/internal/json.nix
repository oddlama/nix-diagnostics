{ takeAtMost }:
let
  inherit (builtins) foldl' stringLength;
  jsonLimits = {
    maxDepth = 64;
    maxNodes = 16384;
    maxCollection = 2048;
    maxStringBytes = 262144;
  };

  invalidJsonResult = remaining: {
    valid = false;
    value = null;
    inherit remaining;
  };

  jsonResult =
    remaining: depth: value:
    if remaining <= 0 || depth > jsonLimits.maxDepth then
      invalidJsonResult 0
    else
      let
        attempted = builtins.tryEval value;
      in
      if !attempted.success then
        invalidJsonResult (remaining - 1)
      else
        let
          evaluated = attempted.value;
          type = builtins.typeOf evaluated;
          afterSelf = remaining - 1;
        in
        if
          builtins.elem type [
            "null"
            "bool"
            "int"
            "float"
          ]
        then
          {
            valid = true;
            value = evaluated;
            remaining = afterSelf;
          }
        else if type == "string" then
          if stringLength evaluated <= jsonLimits.maxStringBytes then
            {
              valid = true;
              value = evaluated;
              remaining = afterSelf;
            }
          else
            invalidJsonResult afterSelf
        else if type == "list" then
          let
            bounded = takeAtMost jsonLimits.maxCollection evaluated;
            state =
              foldl'
                (
                  current: item:
                  if !current.valid then
                    current
                  else
                    let
                      child = jsonResult current.remaining (depth + 1) item;
                    in
                    {
                      inherit (child) valid remaining;
                      values = current.values ++ (if child.valid then [ child.value ] else [ ]);
                    }
                )
                {
                  valid = !bounded.truncated;
                  remaining = afterSelf;
                  values = [ ];
                }
                bounded.values;
          in
          {
            inherit (state) valid remaining;
            value = if state.valid then state.values else null;
          }
        else if type == "set" then
          let
            names = takeAtMost jsonLimits.maxCollection (builtins.attrNames evaluated);
            state =
              foldl'
                (
                  current: name:
                  if !current.valid then
                    current
                  else
                    let
                      child = jsonResult current.remaining (depth + 1) evaluated.${name};
                    in
                    {
                      inherit (child) valid remaining;
                      values = current.values // (if child.valid then { "${name}" = child.value; } else { });
                    }
                )
                {
                  valid = !names.truncated;
                  remaining = afterSelf;
                  values = { };
                }
                names.values;
          in
          {
            inherit (state) valid remaining;
            value = if state.valid then state.values else null;
          }
        else
          invalidJsonResult afterSelf;

  jsonSafe =
    fallback: value:
    let
      result = jsonResult jsonLimits.maxNodes 0 value;
    in
    if result.valid then result.value else fallback;
in
{
  inherit jsonLimits jsonSafe;
}
