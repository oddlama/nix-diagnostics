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
      color =
        if internal.safeString base.color (raw.color or base.color) == "ansi" then "ansi" else "never";
      width = boundedInt 40 240 base.width (raw.width or base.width);
      snippets = internal.safeBool base.snippets (raw.snippets or base.snippets);
      # Reading declared files is an authority, so only the exact opt-in value
      # grants it. Every unrecognized value falls back to embedded content.
      sourceLoading =
        if
          internal.safeString base.sourceLoading (raw.sourceLoading or base.sourceLoading)
          == "declared-files"
        then
          "declared-files"
        else
          "embedded-only";
      contextLines = boundedInt 0 100 base.contextLines (raw.contextLines or base.contextLines);
      tabWidth = boundedInt 1 16 base.tabWidth (raw.tabWidth or base.tabWidth);
      maxDiagnostics = boundedInt 1 1000 base.maxDiagnostics (raw.maxDiagnostics or base.maxDiagnostics);
      maxRenderedDiagnostics = boundedInt 1 4096 base.maxRenderedDiagnostics (
        raw.maxRenderedDiagnostics or base.maxRenderedDiagnostics
      );
      maxOutputBytes = boundedInt 1024 8388608 base.maxOutputBytes (
        raw.maxOutputBytes or base.maxOutputBytes
      );
      maxRelatedDepth = boundedInt 0 64 base.maxRelatedDepth (
        raw.maxRelatedDepth or base.maxRelatedDepth
      );
      maxLabelsPerDiagnostic = boundedInt 0 256 base.maxLabelsPerDiagnostic (
        raw.maxLabelsPerDiagnostic or base.maxLabelsPerDiagnostic
      );
      maxRelationsPerDiagnostic = boundedInt 0 1024 base.maxRelationsPerDiagnostic (
        raw.maxRelationsPerDiagnostic or base.maxRelationsPerDiagnostic
      );
      maxNotesPerDiagnostic = boundedInt 0 512 base.maxNotesPerDiagnostic (
        raw.maxNotesPerDiagnostic or base.maxNotesPerDiagnostic
      );
      maxHelpPerDiagnostic = boundedInt 0 512 base.maxHelpPerDiagnostic (
        raw.maxHelpPerDiagnostic or base.maxHelpPerDiagnostic
      );
      maxSuggestionsPerDiagnostic = boundedInt 0 256 base.maxSuggestionsPerDiagnostic (
        raw.maxSuggestionsPerDiagnostic or base.maxSuggestionsPerDiagnostic
      );
      maxSuggestionEditsPerSuggestion = boundedInt 0 64 base.maxSuggestionEditsPerSuggestion (
        raw.maxSuggestionEditsPerSuggestion or base.maxSuggestionEditsPerSuggestion
      );
      maxContextsPerDiagnostic = boundedInt 0 512 base.maxContextsPerDiagnostic (
        raw.maxContextsPerDiagnostic or base.maxContextsPerDiagnostic
      );
      maxSourceLines = boundedInt 1 256 base.maxSourceLines (raw.maxSourceLines or base.maxSourceLines);
      maxLineBytes = boundedInt 16 16384 base.maxLineBytes (raw.maxLineBytes or base.maxLineBytes);
      maxTextBytes = boundedInt 32 65536 base.maxTextBytes (raw.maxTextBytes or base.maxTextBytes);
      maxUnderline = boundedInt 1 240 base.maxUnderline (raw.maxUnderline or base.maxUnderline);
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
