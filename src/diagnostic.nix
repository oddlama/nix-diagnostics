{
  context,
  internal,
  label,
  suggestion,
}:
let
  validSeverities = [
    "error"
    "warning"
    "advice"
  ];

  normalizeSeverity =
    value:
    let
      safe = internal.safeString null value;
    in
    if safe != null && builtins.elem safe validSeverities then safe else "error";

  normalizeOptionalString = value: internal.safeString null value;

  # A code is the machine-matchable identity of a diagnostic, so an oversized
  # one is shortened rather than discarded. Clipping follows the same rule as
  # every other bounded field: never split a UTF-8 sequence.
  normalizeCode =
    value:
    let
      safe = internal.safeString null value;
      clipped = builtins.substring 0 256 safe;
    in
    if safe == null || safe == "" then
      "diagnostics::uncoded"
    else if builtins.stringLength safe <= 256 then
      safe
    else if internal.isPrintableAscii clipped then
      clipped
    else
      "diagnostics::uncoded";

  normalize =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
      labels = builtins.map label.normalize (internal.asList (attrs.labels or [ ]));
    in
    {
      id = internal.safeId null (attrs.id or null);
      severity = normalizeSeverity (attrs.severity or "error");
      code = normalizeCode (attrs.code or "diagnostics::uncoded");
      message = internal.safeString "invalid diagnostic message" (
        attrs.message or "invalid diagnostic message"
      );
      url = normalizeOptionalString (attrs.url or null);
      inherit labels;
      help = internal.stringsOnly (attrs.help or [ ]);
      notes = internal.stringsOnly (attrs.notes or [ ]);
      causes = internal.idsOnly (attrs.causes or [ ]);
      related = internal.idsOnly (attrs.related or [ ]);
      suggestions =
        let
          attempted = builtins.tryEval (attrs.suggestions or [ ]);
          values = if attempted.success && builtins.isList attempted.value then attempted.value else [ ];
          valid = builtins.filter (
            value:
            let
              item = builtins.tryEval value;
            in
            item.success && builtins.isAttrs item.value
          ) values;
        in
        builtins.map suggestion.normalize valid;
      tags = internal.stringsOnly (attrs.tags or [ ]);
      context =
        let
          attempted = builtins.tryEval (attrs.context or [ ]);
          values = if attempted.success && builtins.isList attempted.value then attempted.value else [ ];
        in
        builtins.map context.normalize values;
      data =
        let
          attempted = builtins.tryEval (attrs.data or { });
        in
        internal.jsonSafe { } (
          if attempted.success && builtins.isAttrs attempted.value then attempted.value else { }
        );
    };

  make =
    severity: specification: normalize (internal.safeAttrs { } specification // { inherit severity; });

  error = make "error";
  warning = make "warning";
  advice = make "advice";

  # Normalizing one appended entry keeps a combinator chain linear. Rebuilding
  # the whole diagnostic per step re-normalized every label, source, and
  # suggestion already in it, which is quadratic in the length of the chain.
  appendEntry = {
    labels = value: [ (label.normalize value) ];
    help = value: internal.stringsOnly [ value ];
    notes = value: internal.stringsOnly [ value ];
    tags = value: internal.stringsOnly [ value ];
    causes = value: internal.idsOnly [ value ];
    related = value: internal.idsOnly [ value ];
    context = value: [ (context.normalize value) ];
    suggestions =
      value:
      let
        attempted = builtins.tryEval value;
      in
      if attempted.success && builtins.isAttrs attempted.value then
        [ (suggestion.normalize attempted.value) ]
      else
        [ ];
  };

  append =
    field: value: diagnostic:
    let
      normalized = normalize diagnostic;
    in
    normalized // { "${field}" = normalized.${field} ++ appendEntry.${field} value; };

  withLabel =
    value: diagnostic:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && attempted.value == null then
      normalize diagnostic
    else
      append "labels" value diagnostic;
  withHelp = value: append "help" value;
  withNote = value: append "notes" value;
  withTag = value: append "tags" value;
  withSuggestion = value: append "suggestions" value;
  withContext = value: append "context" value;
  withCauseId = value: append "causes" value;
  withRelatedId = value: append "related" value;

  withUrl = value: diagnostic: normalize diagnostic // { url = normalizeOptionalString value; };

  withData =
    value: diagnostic:
    let
      attempted = builtins.tryEval value;
    in
    normalize diagnostic
    // {
      data =
        if attempted.success && builtins.isAttrs attempted.value then
          internal.jsonSafe { } attempted.value
        else
          { };
    };

  identify = value: diagnostic: normalize diagnostic // { id = internal.safeId null value; };

  sources =
    diagnostic:
    let
      normalized = normalize diagnostic;
    in
    internal.concatMap (
      item: if builtins.isAttrs item.source then [ item.source ] else [ ]
    ) normalized.labels
    ++ internal.concatMap suggestion.sources normalized.suggestions
    ++ internal.concatMap context.sources normalized.context;

  wireWithoutId =
    diagnostic:
    let
      normalized = normalize diagnostic;
    in
    (removeAttrs normalized [ "id" ])
    // {
      labels = builtins.map label.wire normalized.labels;
      suggestions = builtins.map suggestion.wire normalized.suggestions;
      context = builtins.map context.wire normalized.context;
    };

  wireWithId =
    id: diagnostic:
    wireWithoutId diagnostic
    // {
      id = internal.safeString "diagnostic-unscoped" id;
    };

  # Report construction supplies positional local IDs. This fallback exists for
  # callers serializing one diagnostic outside a report and deliberately avoids
  # deriving identity from mutable human-facing messages.
  wire =
    value:
    let
      normalized = normalize value;
    in
    wireWithId (if normalized.id == null then "diagnostic-unscoped" else normalized.id) normalized;
in
{
  inherit
    advice
    error
    identify
    normalize
    sources
    warning
    wire
    wireWithId
    wireWithoutId
    withCauseId
    withContext
    withData
    withHelp
    withLabel
    withNote
    withRelatedId
    withSuggestion
    withTag
    withUrl
    ;
}
