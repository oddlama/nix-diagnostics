{ internal }:
let
  limits = {
    maxSources = 4096;
    maxDiagnostics = 4096;
    maxRoots = 4096;
    maxLabelsPerDiagnostic = 1024;
    maxRelationsPerDiagnostic = 4096;
    maxTextEntriesPerDiagnostic = 1024;
    maxSuggestionsPerDiagnostic = 256;
    maxEditsPerSuggestion = 256;
    maxProtocolTextBytes = 262144;
    maxReplacementBytes = 1048576;
    maxEmbeddedSourceBytes = 8388608;
  };

  field =
    attrs: name: fallback:
    let
      attempted = builtins.tryEval (attrs.${name} or fallback);
    in
    if attempted.success then attempted.value else fallback;

  listState =
    limit: value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isList attempted.value then
      internal.takeAtMost limit attempted.value
    else
      {
        values = [ ];
        truncated = false;
      };

  attrsState =
    limit: value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isAttrs attempted.value then
      let
        bounded = internal.takeAtMost limit (builtins.attrNames attempted.value);
      in
      bounded // { attrs = attempted.value; }
    else
      {
        values = [ ];
        truncated = false;
        attrs = { };
      };

  oversizedString =
    limit: value:
    let
      attempted = builtins.tryEval value;
    in
    attempted.success
    && builtins.isString attempted.value
    && builtins.stringLength attempted.value > limit;

  anyOversizedString = limit: values: builtins.any (oversizedString limit) values;

  labelExceeds =
    value:
    let
      attempted = builtins.tryEval value;
    in
    attempted.success
    && builtins.isAttrs attempted.value
    && (
      oversizedString limits.maxProtocolTextBytes (field attempted.value "message" null)
      || oversizedString 256 (field attempted.value "source" null)
    );

  editExceeds =
    value:
    let
      attempted = builtins.tryEval value;
    in
    attempted.success
    && builtins.isAttrs attempted.value
    && (
      oversizedString limits.maxReplacementBytes (field attempted.value "replacement" null)
      || oversizedString 256 (field attempted.value "source" null)
    );

  suggestionExceeds =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
      edits = listState limits.maxEditsPerSuggestion (field attrs "edits" [ ]);
    in
    edits.truncated
    || oversizedString limits.maxProtocolTextBytes (field attrs "message" null)
    || builtins.any editExceeds edits.values;

  diagnosticExceeds =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
      labels = listState limits.maxLabelsPerDiagnostic (field attrs "labels" [ ]);
      causes = listState limits.maxRelationsPerDiagnostic (field attrs "causes" [ ]);
      related = listState limits.maxRelationsPerDiagnostic (field attrs "related" [ ]);
      notes = listState limits.maxTextEntriesPerDiagnostic (field attrs "notes" [ ]);
      help = listState limits.maxTextEntriesPerDiagnostic (field attrs "help" [ ]);
      tags = listState limits.maxTextEntriesPerDiagnostic (field attrs "tags" [ ]);
      context = listState limits.maxTextEntriesPerDiagnostic (field attrs "context" [ ]);
      suggestions = listState limits.maxSuggestionsPerDiagnostic (field attrs "suggestions" [ ]);
    in
    labels.truncated
    || causes.truncated
    || related.truncated
    || notes.truncated
    || help.truncated
    || tags.truncated
    || context.truncated
    || suggestions.truncated
    || oversizedString limits.maxProtocolTextBytes (field attrs "code" null)
    || oversizedString limits.maxProtocolTextBytes (field attrs "message" null)
    || oversizedString limits.maxProtocolTextBytes (field attrs "url" null)
    || anyOversizedString limits.maxProtocolTextBytes (notes.values ++ help.values ++ tags.values)
    || builtins.any labelExceeds labels.values
    || builtins.any suggestionExceeds suggestions.values;

  sourceExceeds =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
      origin = field attrs "origin" { };
      path = if builtins.isAttrs origin then field origin "path" null else null;
    in
    oversizedString limits.maxProtocolTextBytes (field attrs "name" null)
    || oversizedString limits.maxProtocolTextBytes (field attrs "language" null)
    || oversizedString limits.maxProtocolTextBytes path
    || oversizedString limits.maxEmbeddedSourceBytes (field attrs "content" null);

  inspect =
    attrs:
    let
      sourceField = builtins.tryEval (attrs.sources or null);
      diagnosticField = builtins.tryEval (attrs.diagnostics or null);
      rootField = builtins.tryEval (attrs.roots or null);
      shape =
        sourceField.success
        && diagnosticField.success
        && rootField.success
        && builtins.isAttrs sourceField.value
        && builtins.isAttrs diagnosticField.value
        && builtins.isList rootField.value;
      sources = attrsState limits.maxSources (if sourceField.success then sourceField.value else { });
      diagnostics = attrsState limits.maxDiagnostics (
        if diagnosticField.success then diagnosticField.value else { }
      );
      roots = listState limits.maxRoots (if rootField.success then rootField.value else [ ]);
      exceeded =
        shape
        && (
          sources.truncated
          || diagnostics.truncated
          || roots.truncated
          || builtins.any (name: sourceExceeds sources.attrs.${name}) sources.values
          || builtins.any (name: diagnosticExceeds diagnostics.attrs.${name}) diagnostics.values
        );
    in
    {
      inherit exceeded shape;
      values = {
        sources = sources.attrs;
        diagnostics = diagnostics.attrs;
        roots = if rootField.success then rootField.value else [ ];
      };
    };
in
{
  inherit inspect limits;
}
