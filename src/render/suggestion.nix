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
          sourceId = internal.safeString "<missing-source>" (edit.source or "<missing-source>");
          source =
            report.sources.${sourceId} or {
              name = sourceId;
              snippets = "location-only";
              content = null;
              origin.kind = "virtual";
            };
          loaded = loadedSources.${sourceId} or (data.load options source);
          resolved = data.resolveSpanLoaded loaded (edit.span or { });
          raw = data.resolveSpan null (edit.span or { });
          location = if resolved != null then resolved else raw;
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
