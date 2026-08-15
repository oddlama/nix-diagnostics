let
  base = {
    mode = "graphical";
    charset = "unicode";
    snippets = true;
    sourceLoading = "declared-files";
    contextLines = 1;
    tabWidth = 4;
    maxDiagnostics = 20;
    maxRenderedDiagnostics = 200;
    maxRelatedDepth = 8;
    maxLabelsPerDiagnostic = 16;
    maxRelationsPerDiagnostic = 32;
    maxNotesPerDiagnostic = 16;
    maxHelpPerDiagnostic = 16;
    maxSuggestionsPerDiagnostic = 8;
    maxContextsPerDiagnostic = 16;
    maxSourceLines = 12;
    maxLineBytes = 240;
    maxTextBytes = 2048;
    maxUnderline = 80;
    emitWarnings = true;
    emitAdvice = false;
    throwStyle = false;
  };
in
{
  default = base;

  ascii = base // {
    charset = "ascii";
  };

  narrated = base // {
    mode = "narrated";
    charset = "ascii";
  };

  compact = base // {
    mode = "compact";
    charset = "ascii";
    snippets = false;
    contextLines = 0;
    maxSourceLines = 0;
    maxUnderline = 0;
  };
}
