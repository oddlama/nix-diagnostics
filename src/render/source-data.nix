{ internal }:
let
  load =
    options: source:
    let
      embedded = internal.safeString null (source.content or null);
      origin = source.origin or { };
      path = internal.safeString null (origin.path or null);
      fileLoadingAllowed = options.sourceLoading == "declared-files";
      # A declared path is foreign data and need not be a usable absolute path.
      # `builtins.pathExists` raises an uncatchable evaluator error on a
      # relative or empty string, so the shape is checked structurally first;
      # the caught boundary then covers whatever else a probe may raise.
      absolutePath = path != null && builtins.substring 0 1 path == "/";
      # `builtins.readFile` raises an uncatchable error on anything which has
      # no file content, so an existing path is read only as a regular file. A
      # directory, a device or a socket is unavailable, and so is a symlink to
      # a directory, which is what a trailing slash tests. A symlink whose
      # target is gone cannot be told from one to a regular file and still
      # aborts the read.
      regularFile =
        let
          type = builtins.readFileType path;
        in
        type == "regular" || (type == "symlink" && !(builtins.pathExists (path + "/")));
      readable =
        let
          probe = builtins.tryEval (
            absolutePath && fileLoadingAllowed && builtins.pathExists path && regularFile
          );
        in
        probe.success && probe.value;
      attempted =
        if embedded != null then
          {
            success = true;
            value = embedded;
            reason = null;
          }
        else if readable then
          internal.forceTry (builtins.readFile path)
          // {
            reason = "unavailable";
          }
        else
          {
            success = false;
            value = null;
            reason = if path != null && !fileLoadingAllowed then "loading-disabled" else "unavailable";
          };
      expectedHash = internal.safeString null (source.hash or null);
      actualHash =
        if attempted.success && builtins.isString attempted.value then
          builtins.hashString "sha256" attempted.value
        else
          null;
      stale = expectedHash != null && actualHash != null && expectedHash != actualHash;
    in
    if attempted.success && builtins.isString attempted.value && !stale then
      let
        lines = internal.splitLines attempted.value;
        total = builtins.length lines;
      in
      {
        available = true;
        content = attempted.value;
        inherit lines;
        rawLines = internal.splitLinesRaw attempted.value;
        # Content ending in a newline leaves an empty remainder which is not a
        # line of the file. Offsets and bounds still need it, so it stays in
        # `lines`; only rendering is bounded by the real line count.
        lineCount = if total > 1 && builtins.elemAt lines (total - 1) == "" then total - 1 else total;
        reason = null;
      }
    else
      {
        available = false;
        content = null;
        lines = [ ];
        rawLines = [ ];
        lineCount = 0;
        reason = if stale then "hash-mismatch" else attempted.reason;
      };

  unavailable = {
    available = false;
    content = null;
    lines = [ ];
    rawLines = [ ];
    lineCount = 0;
    reason = null;
  };

  sourceOf =
    report: id:
    report.sources.${id} or {
      name = id;
      snippets = "location-only";
      content = null;
      origin = {
        kind = "virtual";
      };
    };

  # Snippet policy combines the source's own setting with the restrictions
  # requested by everything citing it. Resolving a source must always go through
  # here, so that no renderer can read content the policy withholds.
  resolve =
    {
      options,
      report,
      id,
      loadedSources ? { },
      restrictions ? [ ],
    }:
    let
      source = sourceOf report id;
      permitted =
        options.snippets
        && (source.snippets or "allow") == "allow"
        && builtins.all (restriction: restriction != "location-only") restrictions;
    in
    {
      inherit permitted source;
      loaded = if permitted then loadedSources.${id} or (load options source) else unavailable;
    };

  unavailableNote =
    loaded:
    if loaded.reason == "hash-mismatch" then
      "source hash mismatch; location only"
    else if loaded.reason == "loading-disabled" then
      "file source loading disabled; location only"
    else
      "source unavailable; location only";

  # Scan line starts until the offset falls inside one. Accumulating a table of
  # every line first cost a list copy per line, on every span endpoint.
  byteLocation =
    rawLines: offset:
    (builtins.foldl'
      (
        state: text:
        if state.found != null then
          state
        else
          let
            size = builtins.stringLength text;
          in
          if offset <= state.offset + size then
            state
            // {
              found = {
                inherit (state) line;
                column = offset - state.offset + 1;
              };
            }
          else
            {
              offset = state.offset + size + 1;
              line = state.line + 1;
              found = null;
            }
      )
      {
        offset = 0;
        line = 1;
        found = null;
      }
      rawLines
    ).found;

  positionInBounds =
    lines: position:
    position != null
    && position.line >= 1
    && position.line <= builtins.length lines
    && position.column >= 1
    && position.column <= builtins.stringLength (builtins.elemAt lines (position.line - 1)) + 1;

  resolveSpanLoaded =
    loaded: value:
    let
      inherit (loaded) content;
    in
    if !builtins.isAttrs value then
      null
    else if (value.encoding or null) == "line-column" then
      let
        rawStart =
          value.start or {
            line = 1;
            column = 1;
          };
        start = {
          line = internal.safeInt 1 (rawStart.line or 1);
          column = internal.safeInt 1 (rawStart.column or 1);
        };
        rawEnd = value.end or null;
        end =
          if rawEnd == null then
            null
          else
            {
              line = internal.safeInt 1 (rawEnd.line or 1);
              column = internal.safeInt 1 (rawEnd.column or 1);
            };
        inherit (loaded) lines;
        ordered =
          end == null || end.line > start.line || (end.line == start.line && end.column >= start.column);
        valid =
          if content == null then
            null
          else
            positionInBounds lines start && (end == null || positionInBounds lines end) && ordered;
      in
      {
        inherit start end valid;
      }
    else if (value.encoding or null) == "utf8-bytes" && content != null then
      let
        offset = internal.safeInt 0 (value.offset or 0);
        size = internal.safeInt 0 (value.length or 0);
        contentSize = builtins.stringLength content;
        valid = offset >= 0 && size >= 0 && offset <= contentSize && size <= contentSize - offset;
      in
      {
        start = if valid then byteLocation loaded.rawLines offset else null;
        end = if valid then byteLocation loaded.rawLines (offset + size) else null;
        inherit valid;
      }
    else
      null;

  resolveSpan =
    content: value:
    resolveSpanLoaded {
      inherit content;
      lines = if content == null then [ ] else internal.splitLines content;
      rawLines = if content == null then [ ] else internal.splitLinesRaw content;
      lineCount = 0;
    } value;

in
{
  inherit
    load
    resolve
    resolveSpan
    resolveSpanLoaded
    sourceOf
    unavailable
    unavailableNote
    ;
}
