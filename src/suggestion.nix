{
  internal,
  source,
  span,
}:
let
  normalizeHash =
    value:
    let
      safe = internal.safeString null value;
    in
    if safe != null && builtins.match "[0-9a-f]{64}" safe != null then safe else null;

  sourceId =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isAttrs attempted.value then
      (source.normalize attempted.value).id
    else
      internal.safeString "<missing-source>" value;

  edit =
    specification:
    let
      attempted = builtins.tryEval specification;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
    in
    {
      source = sourceId (attrs.source or "<missing-source>");
      span = span.normalize (attrs.span or { });
      replacement = internal.safeString "" (attrs.replacement or "");
      expectedHash = normalizeHash (attrs.expectedHash or null);
    };

  normalizeApplicability =
    value:
    let
      safe = internal.safeString "manual" value;
    in
    if
      builtins.elem safe [
        "machine"
        "maybe"
        "manual"
      ]
    then
      safe
    else
      "manual";

  normalize =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
      attemptedEdits = builtins.tryEval (attrs.edits or [ ]);
      edits =
        if attemptedEdits.success && builtins.isList attemptedEdits.value then
          builtins.filter (
            value:
            let
              item = builtins.tryEval value;
            in
            item.success && builtins.isAttrs item.value
          ) attemptedEdits.value
        else
          [ ];
    in
    {
      message = internal.safeString "suggested change" (attrs.message or "suggested change");
      applicability = normalizeApplicability (attrs.applicability or "manual");
      edits = builtins.map edit edits;
    };

  make = normalize;
in
{
  inherit
    edit
    make
    normalize
    ;
}
