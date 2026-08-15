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
      snippets = normalizeSnippetPolicy (specification.snippets or "allow");
      sensitive = snippets == "location-only";
      normalized = {
        name = internal.safeString "<source>" (specification.name or "<source>");
        language = internal.safeString null (specification.language or null);
        inherit snippets;
        origin =
          let
            attempted = builtins.tryEval (specification.origin or { kind = "virtual"; });
          in
          internal.jsonSafe { kind = "virtual"; } (
            if attempted.success && builtins.isAttrs attempted.value then
              attempted.value
            else
              { kind = "virtual"; }
          );
        content = if sensitive then null else internal.safeString null (specification.content or null);
        hash = if sensitive then null else normalizeHash (specification.hash or null);
      };
      fingerprint = builtins.hashString "sha256" (builtins.toJSON normalized);
    in
    normalized
    // {
      __nixDiagnosticsSource = true;
      id = internal.safeId "source-${fingerprint}" (specification.id or "source-${fingerprint}");
    };

  file =
    specification:
    let
      path = toString specification.path;
    in
    make {
      inherit path;
      name = specification.name or (builtins.baseNameOf path);
      language = specification.language or "nix";
      snippets = specification.snippets or "allow";
      content = specification.content or null;
      hash = specification.hash or null;
      id = specification.id or null;
      origin = {
        kind = specification.kind or "file";
        inherit path;
      };
    };

  inline =
    specification:
    let
      snippets = normalizeSnippetPolicy (specification.snippets or "allow");
      hash =
        specification.hash or (
          if snippets == "location-only" then null else builtins.hashString "sha256" specification.content
        );
    in
    make {
      name = specification.name or "<inline>";
      language = specification.language or null;
      inherit snippets hash;
      inherit (specification) content;
      id = specification.id or null;
      origin = {
        kind = "inline";
      };
    };

  generated =
    specification:
    make {
      name = specification.name or "<generated>";
      language = specification.language or null;
      snippets = specification.snippets or "allow";
      content = specification.content or null;
      hash = specification.hash or null;
      id = specification.id or null;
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
    file {
      path = position.file;
      name = position.file;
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
