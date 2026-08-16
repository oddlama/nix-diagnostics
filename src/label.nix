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

  make =
    primary: specification:
    let
      attrs = internal.safeAttrs { } specification;
    in
    {
      source = sourceReference (attrs.source or "<missing-source>");
      span = span.normalize (
        attrs.span or (span.point {
          line = 1;
          column = 1;
        })
      );
      inherit primary;
      snippets =
        let
          value = internal.safeString "inherit" (attrs.snippets or "inherit");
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
      message = internal.safeString null (attrs.message or null);
    };

  primary = make true;
  secondary = make false;

  atAttr =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      location = span.locationFromAttr (attrs.attr or "<missing-attr>") (attrs.attrs or { });
      constructor = if internal.safeBool true (attrs.primary or true) then primary else secondary;
    in
    if location == null then
      null
    else
      constructor {
        inherit (location) source span;
        message = attrs.message or null;
        snippets = attrs.snippets or "inherit";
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
