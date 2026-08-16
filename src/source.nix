{ internal }:
let
  normalizeSnippetPolicy =
    value: if internal.safeString "allow" value == "location-only" then "location-only" else "allow";

  normalizeHash =
    value:
    let
      safe = internal.safeString null value;
    in
    if safe != null && builtins.match "[0-9a-f]{64}" safe != null then safe else null;

  make =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      snippets = normalizeSnippetPolicy (attrs.snippets or "allow");
      sensitive = snippets == "location-only";
      normalized = {
        name = internal.safeString "<source>" (attrs.name or "<source>");
        language = internal.safeString null (attrs.language or null);
        inherit snippets;
        origin =
          let
            attempted = builtins.tryEval (attrs.origin or { kind = "virtual"; });
          in
          internal.jsonSafe { kind = "virtual"; } (
            if attempted.success && builtins.isAttrs attempted.value then
              attempted.value
            else
              { kind = "virtual"; }
          );
        content = if sensitive then null else internal.safeString null (attrs.content or null);
        hash = if sensitive then null else normalizeHash (attrs.hash or null);
      };
      fingerprint = builtins.hashString "sha256" (builtins.toJSON normalized);
    in
    normalized
    // {
      __nixDiagnosticsSource = true;
      id = internal.safeId "source-${fingerprint}" (attrs.id or "source-${fingerprint}");
    };

  file =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      attemptedPath = builtins.tryEval (toString (attrs.path or "<invalid-path>"));
      path = if attemptedPath.success then attemptedPath.value else "<invalid-path>";
    in
    make {
      inherit path;
      name = attrs.name or (builtins.baseNameOf path);
      language = attrs.language or "nix";
      snippets = attrs.snippets or "allow";
      content = attrs.content or null;
      hash = attrs.hash or null;
      id = attrs.id or null;
      origin = {
        kind = attrs.kind or "file";
        inherit path;
      };
    };

  inline =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      snippets = normalizeSnippetPolicy (attrs.snippets or "allow");
      content = internal.safeString null (attrs.content or null);
      hash =
        attrs.hash or (
          if snippets == "location-only" || content == null then
            null
          else
            builtins.hashString "sha256" content
        );
    in
    make {
      name = attrs.name or "<inline>";
      language = attrs.language or null;
      inherit snippets hash content;
      id = attrs.id or null;
      origin = {
        kind = "inline";
      };
    };

  generated =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
    in
    make {
      name = attrs.name or "<generated>";
      language = attrs.language or null;
      snippets = attrs.snippets or "allow";
      content = attrs.content or null;
      hash = attrs.hash or null;
      id = attrs.id or null;
      origin = {
        kind = "generated";
      };
    };

  locationOnly =
    name:
    make {
      inherit name;
      snippets = "location-only";
      content = null;
      origin = {
        kind = "virtual";
      };
    };

  fromPosition =
    position:
    let
      attrs = internal.safeAttrs { } position;
    in
    file {
      path = attrs.file or "<invalid-position>";
      name = attrs.file or "<invalid-position>";
      language = "nix";
    };

  normalize =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isAttrs attempted.value then
      make attempted.value
    else
      locationOnly "<invalid source>";

  wire =
    value:
    let
      source = normalize value;
      public = removeAttrs source [
        "__nixDiagnosticsSource"
        "id"
      ];
    in
    if source.snippets == "location-only" then
      removeAttrs public [
        "content"
        "hash"
      ]
    else
      public;
in
{
  inherit
    file
    fromPosition
    generated
    inline
    locationOnly
    make
    normalize
    wire
    ;
}
