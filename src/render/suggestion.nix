{
  internal,
  ansi,
}:
let
  data = import ./source-data.nix { inherit internal; };
  text = import ./source-text.nix { inherit internal; };

  applicabilityText =
    value:
    if value == "machine" then
      "machine-applicable"
    else if value == "maybe" then
      "review first"
    else
      "manual";

  render =
    {
      report,
      suggestion,
      options,
      loadedSources ? { },
    }:
    let
      attrs = internal.safeAttrs { } suggestion;
      paint = ansi.style options;
      message = internal.truncateDisplay options.maxTextBytes "suggested change" (
        attrs.message or "suggested change"
      );
      applicability = applicabilityText (internal.safeString "manual" (attrs.applicability or "manual"));
      allEdits = internal.asList (attrs.edits or [ ]);
      edits = internal.take options.maxSuggestionEditsPerSuggestion allEdits;
      omitted = builtins.length allEdits - builtins.length edits;
      header = paint.suggestion "  = suggestion (${applicability}): ${message}";

      renderEdit =
        value:
        let
          edit = internal.safeAttrs { } value;
          resolved = data.resolve {
            inherit loadedSources options report;
            id = internal.safeString "<missing-source>" (edit.source or "<missing-source>");
          };
          inherit (resolved) source;
          # An edit which no longer matches the content it was computed against
          # must not resolve its span there, or the preview points confidently
          # at the wrong place.
          expectedHash = internal.safeString null (edit.expectedHash or null);
          current =
            if resolved.loaded.available && expectedHash != null then
              builtins.hashString "sha256" resolved.loaded.content
            else
              null;
          loaded = if current != null && current != expectedHash then data.unavailable else resolved.loaded;
          located = data.resolveSpanLoaded loaded (edit.span or { });
          raw = data.resolveSpan null (edit.span or { });
          location = if located != null then located else raw;
          renderedLocation = text.locationText options source location (edit.span or { });
          replacement = internal.truncateDisplay options.maxTextBytes "" (edit.replacement or "");
          action =
            if replacement == "" then "delete selected text" else "replace with ${builtins.toJSON replacement}";
        in
        "      ${paint.location renderedLocation}: ${paint.suggestion action}";
      renderedEdits = if options.mode == "compact" then [ ] else builtins.map renderEdit edits;
      omission =
        if options.mode == "compact" || omitted == 0 then
          [ ]
        else
          [ (paint.note "      ... ${toString omitted} additional suggestion edits omitted") ];
    in
    builtins.concatStringsSep "\n" ([ header ] ++ renderedEdits ++ omission);
in
{
  inherit render;
}
