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

  sourceReference =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isAttrs attempted.value then
      source.normalize attempted.value
    else
      internal.safeId "<missing-source>" value;

  sourceId =
    value: if builtins.isAttrs value then value.id else internal.safeId "<missing-source>" value;

  edit =
    specification:
    let
      attempted = builtins.tryEval specification;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
    in
    {
      source = sourceReference (attrs.source or "<missing-source>");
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
      normalizedEdits = builtins.map edit edits;
      requestedApplicability = normalizeApplicability (attrs.applicability or "manual");
      machineSafe =
        normalizedEdits != [ ] && builtins.all (item: item.expectedHash != null) normalizedEdits;
    in
    {
      message = internal.safeString "suggested change" (attrs.message or "suggested change");
      applicability =
        if requestedApplicability == "machine" && !machineSafe then "maybe" else requestedApplicability;
      edits = normalizedEdits;
    };

  make = normalize;

  wireEdit =
    value:
    let
      normalized = edit value;
    in
    normalized // { source = sourceId normalized.source; };

  wire =
    value:
    let
      normalized = normalize value;
    in
    normalized // { edits = builtins.map wireEdit normalized.edits; };

  sources =
    value:
    let
      normalized = normalize value;
    in
    builtins.concatLists (
      builtins.map (item: if builtins.isAttrs item.source then [ item.source ] else [ ]) normalized.edits
    );
in
{
  inherit
    edit
    make
    normalize
    sources
    wire
    ;
}
