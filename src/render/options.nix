{ internal }:
let
  mergeOptions = base: overrides: base // (if builtins.isAttrs overrides then overrides else { });

  boundedInt =
    minimum: maximum: fallback: value:
    internal.max minimum (internal.min maximum (internal.safeInt fallback value));

  normalizeOptions =
    base: overrides:
    let
      raw = mergeOptions base overrides;
    in
    {
      mode =
        let
          value = internal.safeString base.mode (raw.mode or base.mode);
        in
        if
          builtins.elem value [
            "graphical"
            "narrated"
            "compact"
          ]
        then
          value
        else
          base.mode;
      charset =
        if internal.safeString base.charset (raw.charset or base.charset) == "ascii" then
          "ascii"
        else
          "unicode";
      snippets = internal.safeBool base.snippets (raw.snippets or base.snippets);
      sourceLoading =
        if
          internal.safeString base.sourceLoading (raw.sourceLoading or base.sourceLoading) == "embedded-only"
        then
          "embedded-only"
        else
          "declared-files";
      contextLines = boundedInt 0 100 base.contextLines (raw.contextLines or base.contextLines);
      tabWidth = boundedInt 1 16 base.tabWidth (raw.tabWidth or base.tabWidth);
      maxDiagnostics = boundedInt 1 200 base.maxDiagnostics (raw.maxDiagnostics or base.maxDiagnostics);
      maxRenderedDiagnostics = boundedInt 1 500 base.maxRenderedDiagnostics (
        raw.maxRenderedDiagnostics or base.maxRenderedDiagnostics
      );
      maxOutputBytes = boundedInt 1024 1048576 base.maxOutputBytes (
        raw.maxOutputBytes or base.maxOutputBytes
      );
      maxRelatedDepth = boundedInt 0 32 base.maxRelatedDepth (
        raw.maxRelatedDepth or base.maxRelatedDepth
      );
      maxLabelsPerDiagnostic = boundedInt 0 64 base.maxLabelsPerDiagnostic (
        raw.maxLabelsPerDiagnostic or base.maxLabelsPerDiagnostic
      );
      maxRelationsPerDiagnostic = boundedInt 0 128 base.maxRelationsPerDiagnostic (
        raw.maxRelationsPerDiagnostic or base.maxRelationsPerDiagnostic
      );
      maxNotesPerDiagnostic = boundedInt 0 128 base.maxNotesPerDiagnostic (
        raw.maxNotesPerDiagnostic or base.maxNotesPerDiagnostic
      );
      maxHelpPerDiagnostic = boundedInt 0 128 base.maxHelpPerDiagnostic (
        raw.maxHelpPerDiagnostic or base.maxHelpPerDiagnostic
      );
      maxSuggestionsPerDiagnostic = boundedInt 0 64 base.maxSuggestionsPerDiagnostic (
        raw.maxSuggestionsPerDiagnostic or base.maxSuggestionsPerDiagnostic
      );
      maxContextsPerDiagnostic = boundedInt 0 128 base.maxContextsPerDiagnostic (
        raw.maxContextsPerDiagnostic or base.maxContextsPerDiagnostic
      );
      maxSourceLines = boundedInt 1 64 base.maxSourceLines (raw.maxSourceLines or base.maxSourceLines);
      maxLineBytes = boundedInt 16 4096 base.maxLineBytes (raw.maxLineBytes or base.maxLineBytes);
      maxTextBytes = boundedInt 32 8192 base.maxTextBytes (raw.maxTextBytes or base.maxTextBytes);
      maxUnderline = boundedInt 1 256 base.maxUnderline (raw.maxUnderline or base.maxUnderline);
      throwStyle = internal.safeBool base.throwStyle (raw.throwStyle or base.throwStyle);
    }
    // (
      if raw ? rootIds && builtins.isList raw.rootIds then
        { rootIds = internal.idsOnly raw.rootIds; }
      else
        { }
    );

in
{
  inherit normalizeOptions;
}
