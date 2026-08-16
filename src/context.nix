{
  internal,
  label,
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

  normalize =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isString attempted.value then
      internal.safeString "invalid diagnostic context" attempted.value
    else if attempted.success && builtins.isAttrs attempted.value then
      let
        attrs = attempted.value;
        public = internal.jsonSafe { } (
          removeAttrs attrs [
            "source"
            "span"
            "label"
          ]
        );
      in
      public
      // (if attrs ? source then { source = sourceReference attrs.source; } else { })
      // (if attrs ? span then { span = span.normalize attrs.span; } else { })
      // (if attrs ? label then { label = label.normalize attrs.label; } else { })
    else
      {
        message = "invalid diagnostic context";
      };

  make = normalize;

  sourceId =
    value: if builtins.isAttrs value then value.id else internal.safeId "<missing-source>" value;

  wire =
    value:
    let
      normalized = normalize value;
    in
    if !builtins.isAttrs normalized then
      normalized
    else
      normalized
      // (if normalized ? source then { source = sourceId normalized.source; } else { })
      // (if normalized ? label then { label = label.wire normalized.label; } else { });

  sources =
    value:
    let
      normalized = normalize value;
    in
    if !builtins.isAttrs normalized then
      [ ]
    else
      (if normalized ? source && builtins.isAttrs normalized.source then [ normalized.source ] else [ ])
      ++ (
        if
          normalized ? label && builtins.isAttrs normalized.label && builtins.isAttrs normalized.label.source
        then
          [ normalized.label.source ]
        else
          [ ]
      );
in
{
  inherit
    make
    normalize
    sources
    wire
    ;
}
