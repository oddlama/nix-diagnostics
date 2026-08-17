let
  base = {
    mode = "graphical";
    charset = "unicode";
    color = "never";
    width = 120;
    snippets = true;
    sourceLoading = "embedded-only";
    contextLines = 1;
    tabWidth = 4;
    maxDiagnostics = 100;
    maxRenderedDiagnostics = 500;
    maxOutputBytes = 1048576;
    maxRelatedDepth = 16;
    maxLabelsPerDiagnostic = 64;
    maxRelationsPerDiagnostic = 128;
    maxNotesPerDiagnostic = 32;
    maxHelpPerDiagnostic = 32;
    maxSuggestionsPerDiagnostic = 32;
    maxSuggestionEditsPerSuggestion = 8;
    maxContextsPerDiagnostic = 64;
    maxSourceLines = 24;
    maxLineBytes = 4096;
    maxTextBytes = 8192;
    maxUnderline = 120;
    throwStyle = false;
  };
in
{
  default = base;

  ansi = base // {
    color = "ansi";
  };

  ascii = base // {
    charset = "ascii";
  };

  files = base // {
    sourceLoading = "declared-files";
  };

  ansiFiles = base // {
    color = "ansi";
    sourceLoading = "declared-files";
  };

  narrated = base // {
    mode = "narrated";
    charset = "ascii";
  };

  # `snippets = false` is what suppresses source excerpts; the per-window line
  # and underline caps have positive minimums and would only be clamped back up.
  compact = base // {
    mode = "compact";
    charset = "ascii";
    snippets = false;
    contextLines = 0;
  };
}
