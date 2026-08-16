{
  internal,
  source,
  span,
}:
let
  sourceReference =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isAttrs attempted.value then
      source.normalize attempted.value
    else
      internal.safeId "<missing-source>" value;

  make = primary: specification: {
    source = sourceReference (specification.source or "<missing-source>");
    span = span.normalize (
      specification.span or (span.point {
        line = 1;
        column = 1;
      })
    );
    inherit primary;
    snippets =
      let
        value = internal.safeString "inherit" (specification.snippets or "inherit");
      in
      if
        builtins.elem value [
          "inherit"
          "allow"
          "location-only"
        ]
      then
        value
      else
        "inherit";
    message = internal.safeString null (specification.message or null);
  };

  primary = make true;
  secondary = make false;

  atAttr =
    specification:
    let
      location = span.locationFromAttr specification.attr specification.attrs;
      constructor = if internal.safeBool true (specification.primary or true) then primary else secondary;
    in
    if location == null then
      null
    else
      constructor {
        inherit (location) source span;
        message = specification.message or null;
        snippets = specification.snippets or "inherit";
      };

  normalize =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isAttrs attempted.value then
      make (internal.safeBool false (attempted.value.primary or false)) attempted.value
    else
      secondary {
        source = source.locationOnly "<invalid source>";
        span = span.point {
          line = 1;
          column = 1;
        };
        message = "invalid diagnostic label";
      };

  wire =
    value:
    let
      label = normalize value;
    in
    label
    // {
      source =
        if builtins.isAttrs label.source then
          label.source.id
        else
          internal.safeId "<missing-source>" label.source;
    };
in
{
  inherit
    atAttr
    normalize
    primary
    secondary
    wire
    ;
}
