{ internal, source }:
let
  equivalent =
    left: right:
    let
      attempted = internal.forceTry (left == right);
    in
    attempted.success && attempted.value;

  fingerprint =
    namespace: requested: value:
    let
      material = builtins.toJSON (internal.jsonSafe "<malformed>" value);
    in
    builtins.hashString "sha256" (
      builtins.toJSON [
        namespace
        requested
        material
      ]
    );

  freshId =
    namespace: used: requested: value:
    let
      digest = fingerprint namespace requested value;
      shortCandidate = "${requested}~${builtins.substring 0 16 digest}";
      fullCandidate = "${requested}~${digest}";
      hashCandidate = "${namespace}-${digest}";
      usable =
        candidate:
        internal.safeId null candidate != null
        && (!builtins.hasAttr candidate used || equivalent used.${candidate} value);
    in
    if usable shortCandidate then
      shortCandidate
    else if usable fullCandidate then
      fullCandidate
    else if usable hashCandidate then
      hashCandidate
    else
      "${hashCandidate}-${toString (builtins.length (builtins.attrNames used))}";

  diagnosticReferences =
    value:
    if !builtins.isAttrs value then
      [ ]
    else
      internal.idsOnly (value.causes or [ ]) ++ internal.idsOnly (value.related or [ ]);

  # Deduplication compares candidates before their own cause and related
  # references have been rewritten, so an entry whose references are about to be
  # renamed is not comparable yet and must never deduplicate. Seed that set with
  # the entries which already differ, then grow it through inbound references
  # until it settles. Growth is monotone over a finite key set, so it always
  # terminates; over-approximating only costs deduplication, never correctness.
  incomparableDiagnostics =
    left: right:
    let
      names = builtins.attrNames right;
      seed = builtins.listToAttrs (
        builtins.concatMap (
          name:
          if builtins.hasAttr name left && !equivalent left.${name} right.${name} then
            [
              {
                inherit name;
                value = true;
              }
            ]
          else
            [ ]
        ) names
      );
      grow =
        remaining: marked:
        let
          next = builtins.foldl' (
            state: name:
            if
              builtins.hasAttr name state
              || !builtins.hasAttr name left
              || !builtins.any (reference: builtins.hasAttr reference marked) (diagnosticReferences right.${name})
            then
              state
            else
              state
              // {
                "${name}" = true;
              }
          ) marked names;
        in
        if remaining <= 0 || next == marked then next else grow (remaining - 1) next;
    in
    grow (builtins.length names) seed;

  # Build a report-local renaming plan. Compatible entries deduplicate unless
  # `blocked` marks them as not yet comparable. A conflicting right-hand entry
  # receives a deterministic ID and all known references in that report are
  # rewritten before insertion.
  planNamespace =
    namespace: blocked: left: right:
    builtins.foldl'
      (
        state: requested:
        let
          value = right.${requested};
          comparable = !builtins.hasAttr requested blocked;
          target =
            if comparable && !builtins.hasAttr requested state.used then
              requested
            else if comparable && equivalent state.used.${requested} value then
              requested
            else
              freshId namespace state.used requested value;
          alreadyPresent = builtins.hasAttr target state.used && equivalent state.used.${target} value;
        in
        {
          used = state.used // {
            "${target}" = value;
          };
          additions = state.additions // (if alreadyPresent then { } else { "${target}" = value; });
          mapping = state.mapping // {
            "${requested}" = target;
          };
        }
      )
      {
        used = left;
        additions = { };
        mapping = { };
      }
      (builtins.attrNames right);

  mapReference =
    mapping: value:
    let
      id = internal.safeId null value;
    in
    if id == null then value else mapping.${id} or id;

  mapList = function: value: if builtins.isList value then builtins.map function value else value;

  rewriteLabelSources =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value // { source = mapReference mapping (value.source or null); };

  rewriteEditSources =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value // { source = mapReference mapping (value.source or null); };

  rewriteSuggestionSources =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value // { edits = mapList (rewriteEditSources mapping) (value.edits or [ ]); };

  rewriteContextSources =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value
      // (if value ? source then { source = mapReference mapping value.source; } else { })
      // (if value ? label then { label = rewriteLabelSources mapping value.label; } else { });

  rewriteDiagnosticSources =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value
      // {
        labels = mapList (rewriteLabelSources mapping) (value.labels or [ ]);
        suggestions = mapList (rewriteSuggestionSources mapping) (value.suggestions or [ ]);
        context = mapList (rewriteContextSources mapping) (value.context or [ ]);
      };

  rewriteDiagnosticIds =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value
      // {
        causes = mapList (mapReference mapping) (value.causes or [ ]);
        related = mapList (mapReference mapping) (value.related or [ ]);
      };

  sourceEntry =
    value:
    let
      normalized = source.normalize value;
    in
    {
      inherit (normalized) id;
      value = source.wire normalized;
    };

  assignEntries =
    namespace: entries:
    builtins.foldl'
      (
        state: entry:
        let
          requested = entry.id;
          target =
            if !builtins.hasAttr requested state.values then
              requested
            else if equivalent state.values.${requested} entry.value then
              requested
            else
              freshId namespace state.values requested entry.value;
        in
        {
          values = state.values // {
            "${target}" = entry.value;
          };
          ids = state.ids ++ [ target ];
        }
      )
      {
        values = { };
        ids = [ ];
      }
      entries;

  assignEntriesStrict =
    namespace: entries:
    builtins.foldl'
      (
        state: entry:
        let
          requested = entry.id;
          present = builtins.hasAttr requested state.values;
          compatible = present && equivalent state.values.${requested} entry.value;
        in
        if !present then
          {
            values = state.values // {
              "${requested}" = entry.value;
            };
            ids = state.ids ++ [ requested ];
            inherit (state) conflicts;
          }
        else if compatible then
          state
        else
          state
          // {
            conflicts = state.conflicts // {
              "${requested}" = {
                inherit namespace;
                id = requested;
              };
            };
          }
      )
      {
        values = { };
        ids = [ ];
        conflicts = { };
      }
      entries;
in
{
  inherit
    assignEntries
    assignEntriesStrict
    fingerprint
    incomparableDiagnostics
    mapReference
    planNamespace
    rewriteDiagnosticIds
    rewriteDiagnosticSources
    sourceEntry
    ;
}
