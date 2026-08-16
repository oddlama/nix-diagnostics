{
  diagnostic,
  internal,
  source,
  span,
}:
let
  format = "nix-diagnostics";
  version = 1;
  admission = import ./report/admission.nix { inherit internal; };

  graphLimits = {
    maxDiagnostics = 2048;
    maxEdges = 8192;
    maxDepth = 256;
    maxIssues = 128;
  };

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

  # Build a report-local renaming plan. Compatible entries deduplicate. A
  # conflicting right-hand entry receives a deterministic ID and all known
  # references in that report are rewritten before insertion.
  planNamespace =
    namespace: left: right:
    builtins.foldl'
      (
        state: requested:
        let
          value = right.${requested};
          target =
            if !builtins.hasAttr requested state.used then
              requested
            else if equivalent state.used.${requested} value then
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
      value
      // {
        source = mapReference mapping (value.source or null);
      };

  rewriteEditSources =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value
      // {
        source = mapReference mapping (value.source or null);
      };

  rewriteSuggestionSources =
    mapping: value:
    if !builtins.isAttrs value then
      value
    else
      value
      // {
        edits = mapList (rewriteEditSources mapping) (value.edits or [ ]);
      };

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

  collectSourceEntries =
    diagnostics:
    internal.concatMap (item: builtins.map sourceEntry (diagnostic.sources item)) diagnostics;

  normalizeDiagnostics =
    values:
    builtins.genList (
      index:
      let
        normalized = diagnostic.normalize (builtins.elemAt values index);
        id = if normalized.id == null then "diagnostic-${toString index}" else normalized.id;
        wire = diagnostic.wireWithId id normalized;
      in
      {
        inherit id;
        value = removeAttrs wire [ "id" ];
      }
    ) (builtins.length values);

  normalizeSourceEntries =
    values:
    if builtins.isList values then
      builtins.map sourceEntry values
    else if builtins.isAttrs values then
      builtins.map (
        id:
        let
          value = values.${id};
          attempted = builtins.tryEval value;
          fallbackSource = source.locationOnly id;
          normalizedSource =
            if attempted.success && builtins.isAttrs attempted.value then
              source.normalize (attempted.value // { inherit id; })
            else
              fallbackSource;
          normalized = internal.jsonSafe (source.wire fallbackSource) (source.wire normalizedSource);
        in
        {
          inherit (normalizedSource) id;
          value = normalized;
        }
      ) (builtins.attrNames values)
    else
      [ ];

  invalidRootIssue =
    let
      data = {
        kind = "invalid-root-id";
        maximumBytes = 256;
      };
      id = "protocol-${fingerprint "invalid-id" "root" data}";
    in
    diagnostic.identify id (
      diagnostic.error {
        code = "diagnostics::invalid-id";
        message = "report roots contain an empty, oversized, or non-string ID";
        data.diagnostics = data;
      }
    );

  conflictIssue =
    conflict:
    let
      id = "protocol-${fingerprint "duplicate-id" conflict.id conflict}";
    in
    diagnostic.identify id (
      diagnostic.error {
        code = "diagnostics::duplicate-id";
        message = "conflicting ${conflict.namespace} entries use report-local ID `${conflict.id}`";
        data.diagnostics = {
          kind = "duplicate-id";
          inherit (conflict) id namespace;
        };
      }
    );

  make =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      attemptedDiagnostics = builtins.tryEval (attrs.diagnostics or [ ]);
      inputDiagnostics =
        if attemptedDiagnostics.success && builtins.isList attemptedDiagnostics.value then
          attemptedDiagnostics.value
        else
          [ ];
      attemptedSources = builtins.tryEval (attrs.sources or { });
      inputSources = if attemptedSources.success then attemptedSources.value else { };
      attemptedRoots = builtins.tryEval (attrs.roots or null);
      explicitRoots = if attemptedRoots.success then attemptedRoots.value else null;
      assigned = assignEntriesStrict "diagnostic" (normalizeDiagnostics inputDiagnostics);
      sourceAssigned = assignEntriesStrict "source" (
        normalizeSourceEntries inputSources ++ collectSourceEntries inputDiagnostics
      );
      conflicts = internal.attrValues assigned.conflicts ++ internal.attrValues sourceAssigned.conflicts;
      validExplicitRoots = if builtins.isList explicitRoots then internal.idsOnly explicitRoots else [ ];
      invalidExplicitRoots =
        explicitRoots != null
        && (
          !builtins.isList explicitRoots
          || builtins.length validExplicitRoots != builtins.length explicitRoots
        );
      issues =
        builtins.map conflictIssue conflicts
        ++ (if invalidExplicitRoots then [ invalidRootIssue ] else [ ]);
      issueAssigned = assignEntries "diagnostic" (normalizeDiagnostics issues);
      requestedRoots =
        if explicitRoots == null then
          assigned.ids
        else if builtins.isList explicitRoots then
          validExplicitRoots
        else
          [ ];
      roots = internal.unique (requestedRoots ++ issueAssigned.ids);
      safeSources = builtins.foldl' (
        values: conflict:
        if conflict.namespace == "source" then
          values // { "${conflict.id}" = source.wire (source.locationOnly conflict.id); }
        else
          values
      ) sourceAssigned.values conflicts;
    in
    {
      inherit format version roots;
      sources = safeSources;
      diagnostics = assigned.values // issueAssigned.values;
    };

  fromList = diagnostics: make { inherit diagnostics; };

  invalidWireReport =
    {
      code ? "diagnostics::invalid-report",
      message ? "invalid diagnostic report",
      data ? { },
    }:
    fromList [
      (diagnostic.error {
        inherit code message;
        data.diagnostics = data;
      })
    ];

  normalizeWireLabel =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else { };
      snippets = internal.safeString "inherit" (attrs.snippets or "inherit");
    in
    {
      source = internal.safeId "<missing-source>" (attrs.source or "<missing-source>");
      span = span.normalize (attrs.span or { });
      primary = internal.safeBool false (attrs.primary or false);
      snippets =
        if
          builtins.elem snippets [
            "inherit"
            "allow"
            "location-only"
          ]
        then
          snippets
        else
          "inherit";
      message = internal.safeString null (attrs.message or null);
    };

  normalizeWireDiagnostic =
    id: value:
    let
      attempted = builtins.tryEval value;
    in
    if !attempted.success || !builtins.isAttrs attempted.value then
      removeAttrs (diagnostic.wireWithId id (
        diagnostic.error {
          code = "diagnostics::invalid-diagnostic";
          message = "diagnostic `${id}` is malformed";
          data.diagnostics = {
            kind = "invalid-diagnostic";
            inherit id;
          };
        }
      )) [ "id" ]
    else
      let
        attrs = attempted.value;
        normalized = diagnostic.normalize (
          attrs
          // {
            inherit id;
            labels = [ ];
          }
        );
      in
      diagnostic.wireWithoutId normalized
      // {
        labels = builtins.map normalizeWireLabel (internal.asList (attrs.labels or [ ]));
      };

  normalizeWireSource =
    id: value:
    let
      attempted = builtins.tryEval value;
    in
    if attempted.success && builtins.isAttrs attempted.value then
      source.wire (attempted.value // { inherit id; })
    else
      source.wire (source.locationOnly id);

  hasAdmittedWireShape =
    attrs: inspection:
    inspection.shape
    && !inspection.exceeded
    && internal.safeString null (attrs.format or null) == format
    && internal.safeInt 0 (attrs.version or 0) == version
    &&
      builtins.length (internal.idsOnly inspection.values.roots)
      == builtins.length inspection.values.roots
    && builtins.all (id: internal.safeId null id != null) (
      builtins.attrNames inspection.values.sources ++ builtins.attrNames inspection.values.diagnostics
    );

  hasWireShape =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else null;
      inspection = if attrs == null then null else admission.inspect attrs;
    in
    attrs != null && hasAdmittedWireShape attrs inspection;

  fromWire =
    value:
    let
      attempted = builtins.tryEval value;
      attrs = if attempted.success && builtins.isAttrs attempted.value then attempted.value else null;
      observedFormat = if attrs == null then null else internal.safeString null (attrs.format or null);
      observedVersion = if attrs == null then null else internal.safeInt null (attrs.version or null);
      inspection = if attrs == null then null else admission.inspect attrs;
    in
    if attrs == null then
      invalidWireReport { message = "diagnostic report evaluation failed"; }
    else if observedFormat != format then
      invalidWireReport {
        code = "diagnostics::invalid-format";
        message = "unsupported diagnostic report format";
        data = {
          kind = "invalid-format";
          observed = observedFormat;
          expected = format;
        };
      }
    else if observedVersion != version then
      invalidWireReport {
        code = "diagnostics::unsupported-version";
        message = "unsupported nix-diagnostics protocol version";
        data = {
          kind = "unsupported-version";
          observed = observedVersion;
          expected = version;
        };
      }
    else if !inspection.shape then
      invalidWireReport {
        message = "malformed nix-diagnostics report";
        data.kind = "malformed-report";
      }
    else if inspection.exceeded then
      invalidWireReport {
        code = "diagnostics::report-limit";
        message = "diagnostic report exceeds admission safety limits";
        data = {
          kind = "report-limit";
          inherit (admission) limits;
        };
      }
    else if !hasAdmittedWireShape attrs inspection then
      invalidWireReport {
        message = "malformed nix-diagnostics report";
        data.kind = "malformed-report";
      }
    else
      {
        inherit format version;
        sources = internal.mapAttrs normalizeWireSource inspection.values.sources;
        diagnostics = internal.mapAttrs normalizeWireDiagnostic inspection.values.diagnostics;
        roots = internal.unique (internal.idsOnly inspection.values.roots);
      };

  isWire = hasWireShape;

  normalize =
    value:
    let
      attempted = builtins.tryEval value;
      nativeDiagnostics =
        if attempted.success && builtins.isAttrs attempted.value then
          builtins.tryEval (attempted.value.diagnostics or null)
        else
          {
            success = false;
            value = null;
          };
    in
    if !attempted.success then
      invalidWireReport { message = "diagnostic report evaluation failed"; }
    else if builtins.isList attempted.value then
      fromList attempted.value
    else if nativeDiagnostics.success && builtins.isList nativeDiagnostics.value then
      make attempted.value
    else
      fromWire attempted.value;

  relationsOf =
    known: id:
    if !builtins.hasAttr id known || !builtins.isAttrs known.${id} then
      [ ]
    else
      internal.idsOnly (known.${id}.causes or [ ]) ++ internal.idsOnly (known.${id}.related or [ ]);

  sourceReferencesOf =
    from: value:
    if !builtins.isAttrs value then
      [ ]
    else
      let
        reference =
          location: raw:
          let
            id = internal.safeId null raw;
          in
          if id == null then
            [ ]
          else
            [
              {
                inherit from location;
                to = id;
                relation = "source";
              }
            ];
        labelReferences = internal.concatMap (
          label: if builtins.isAttrs label then reference "label" (label.source or null) else [ ]
        ) (internal.asList (value.labels or [ ]));
        suggestionReferences = internal.concatMap (
          suggestion:
          if !builtins.isAttrs suggestion then
            [ ]
          else
            internal.concatMap (
              edit: if builtins.isAttrs edit then reference "suggestion edit" (edit.source or null) else [ ]
            ) (internal.asList (suggestion.edits or [ ]))
        ) (internal.asList (value.suggestions or [ ]));
        contextReferences = internal.concatMap (
          context:
          if !builtins.isAttrs context then
            [ ]
          else
            (if context ? source then reference "context" context.source else [ ])
            ++ (
              if context ? label && builtins.isAttrs context.label then
                reference "context label" (context.label.source or null)
              else
                [ ]
            )
        ) (internal.asList (value.context or [ ]));
      in
      labelReferences ++ suggestionReferences ++ contextReferences;

  reachableFrom =
    known: roots:
    let
      maxSteps = graphLimits.maxDiagnostics + graphLimits.maxEdges;
      walk =
        state:
        if state.pending == [ ] then
          state
        else if
          state.steps >= maxSteps
          || builtins.length state.values >= graphLimits.maxDiagnostics
          || state.edgeCount >= graphLimits.maxEdges
        then
          state // { truncated = true; }
        else
          let
            id = builtins.head state.pending;
            remaining = builtins.tail state.pending;
          in
          if builtins.hasAttr id state.seen || !builtins.hasAttr id known then
            walk (
              state
              // {
                pending = remaining;
                steps = state.steps + 1;
              }
            )
          else
            let
              references = relationsOf known id;
              remainingEdges = graphLimits.maxEdges - state.edgeCount;
              selectedReferences = internal.take remainingEdges references;
            in
            walk {
              pending = remaining ++ selectedReferences;
              seen = state.seen // {
                "${id}" = true;
              };
              values = state.values ++ [ id ];
              steps = state.steps + 1;
              edgeCount = state.edgeCount + builtins.length selectedReferences;
              truncated = state.truncated || builtins.length selectedReferences < builtins.length references;
            };
    in
    walk {
      pending = internal.idsOnly roots;
      seen = { };
      values = [ ];
      steps = 0;
      edgeCount = 0;
      truncated = false;
    };

  reachableIds =
    reportValue:
    let
      report = normalize reportValue;
    in
    (reachableFrom report.diagnostics report.roots).values;

  graphInspection =
    reportValue:
    let
      report = normalize reportValue;
      known = report.diagnostics;
      reachable = reachableFrom known report.roots;
      active = reachable.values;
      rootIds = internal.idsOnly report.roots;
      selectedRootIds = internal.take graphLimits.maxEdges rootIds;
      rootEdges = builtins.map (to: {
        from = null;
        inherit to;
        relation = "root";
      }) selectedRootIds;
      edgeState =
        builtins.foldl'
          (
            state: from:
            if builtins.length state.edges >= graphLimits.maxEdges then
              state // { truncated = true; }
            else
              let
                value = known.${from};
                causes = if builtins.isAttrs value then internal.idsOnly (value.causes or [ ]) else [ ];
                related = if builtins.isAttrs value then internal.idsOnly (value.related or [ ]) else [ ];
                remaining = graphLimits.maxEdges - builtins.length state.edges;
                selectedCauses = internal.take remaining causes;
                remainingAfterCauses = remaining - builtins.length selectedCauses;
                selectedRelated = internal.take remainingAfterCauses related;
                newEdges =
                  builtins.map (to: {
                    inherit from to;
                    relation = "cause";
                  }) selectedCauses
                  ++ builtins.map (to: {
                    inherit from to;
                    relation = "related";
                  }) selectedRelated;
              in
              {
                edges = state.edges ++ newEdges;
                truncated =
                  state.truncated
                  || builtins.length selectedCauses < builtins.length causes
                  || builtins.length selectedRelated < builtins.length related;
              }
          )
          {
            edges = rootEdges;
            truncated = builtins.length selectedRootIds < builtins.length rootIds;
          }
          active;
      relationEdges = builtins.filter (edge: edge.relation != "root") edgeState.edges;
      sourceReferenceState =
        builtins.foldl'
          (
            state: from:
            let
              references = sourceReferencesOf from known.${from};
              remaining = graphLimits.maxEdges - builtins.length state.references;
              selected = internal.take remaining references;
            in
            {
              references = state.references ++ selected;
              truncated = state.truncated || builtins.length selected < builtins.length references;
            }
          )
          {
            references = [ ];
            truncated = false;
          }
          active;
      danglingDiagnostics = builtins.filter (edge: !builtins.hasAttr edge.to known) (
        rootEdges ++ relationEdges
      );
      danglingSources = builtins.filter (
        reference: !builtins.hasAttr reference.to report.sources
      ) sourceReferenceState.references;
      dangling = danglingDiagnostics ++ danglingSources;
      neighbors =
        id:
        builtins.map (edge: edge.to) (
          builtins.filter (
            edge: edge.relation == "cause" && edge.from == id && builtins.hasAttr edge.to known
          ) relationEdges
        );
      walk =
        state: stack: id:
        let
          cycleStart = internal.indexOf id stack;
        in
        if cycleStart != null then
          if builtins.length state.cycles >= graphLimits.maxIssues then
            state // { issueLimitReached = true; }
          else
            state
            // {
              cycles = state.cycles ++ [
                (internal.sublist cycleStart (builtins.length stack - cycleStart) stack ++ [ id ])
              ];
            }
        else if builtins.length stack >= graphLimits.maxDepth then
          state // { depthLimitReached = true; }
        else if builtins.hasAttr id state.done || !builtins.hasAttr id known then
          state
        else
          let
            descended = builtins.foldl' (current: next: walk current (stack ++ [ id ]) next) state (
              neighbors id
            );
          in
          descended
          // {
            done = descended.done // {
              "${id}" = true;
            };
          };
      traversed = builtins.foldl' (state: id: walk state [ ] id) {
        done = { };
        cycles = [ ];
        depthLimitReached = false;
        issueLimitReached = false;
      } active;
      unreachable = builtins.filter (id: !builtins.hasAttr id reachable.seen) (builtins.attrNames known);
      issueForDangling =
        edge:
        let
          origin = if edge.from == null then "report roots" else "diagnostic `${edge.from}`";
          location = if edge ? location then " in its ${edge.location}" else "";
          id = "protocol-${fingerprint "dangling" edge.to edge}";
        in
        diagnostic.identify id (
          diagnostic.error {
            code = "diagnostics::dangling-reference";
            message = "${origin} has a dangling ${edge.relation} reference${location} to `${edge.to}`";
            data.diagnostics = {
              kind = "dangling-reference";
              inherit (edge) from relation to;
            };
          }
        );
      issueForCycle =
        cycle:
        let
          text = builtins.concatStringsSep " -> " cycle;
          id = "protocol-${fingerprint "cycle" text cycle}";
        in
        diagnostic.identify id (
          diagnostic.error {
            code = "diagnostics::causal-cycle";
            message = "diagnostic relation cycle: ${text}";
            data.diagnostics = {
              kind = "relation-cycle";
              path = cycle;
            };
          }
        );
      rawIssues = builtins.map issueForDangling dangling ++ builtins.map issueForCycle traversed.cycles;
      limitsReached =
        reachable.truncated
        || edgeState.truncated
        || sourceReferenceState.truncated
        || traversed.depthLimitReached
        || traversed.issueLimitReached
        || builtins.length rawIssues > graphLimits.maxIssues;
      graphLimitIssue =
        let
          data = {
            kind = "graph-limit";
            reachableTruncated = reachable.truncated;
            edgesTruncated = edgeState.truncated;
            sourceReferencesTruncated = sourceReferenceState.truncated;
            depthTruncated = traversed.depthLimitReached;
            issuesTruncated = traversed.issueLimitReached || builtins.length rawIssues > graphLimits.maxIssues;
            inherit graphLimits;
          };
          id = "protocol-${fingerprint "graph-limit" "validation" data}";
        in
        diagnostic.identify id (
          diagnostic.error {
            code = "diagnostics::graph-limit";
            message = "diagnostic graph exceeds validation safety limits";
            data.diagnostics = data;
          }
        );
      findingLimit = graphLimits.maxIssues - (if limitsReached then 1 else 0);
      issues =
        internal.take findingLimit rawIssues ++ (if limitsReached then [ graphLimitIssue ] else [ ]);
    in
    {
      ok = issues == [ ];
      inherit dangling issues unreachable;
      cycleWitnesses = traversed.cycles;
      truncated = limitsReached;
    };

  validationReport = report: fromList (graphInspection report).issues;

  mergeOne =
    result: nextValue:
    let
      next = normalize nextValue;
      sourcePlan = planNamespace "source" result.sources next.sources;
      sourceRewritten = internal.mapAttrs (
        _: rewriteDiagnosticSources sourcePlan.mapping
      ) next.diagnostics;
      diagnosticPlan = planNamespace "diagnostic" result.diagnostics sourceRewritten;
      rewrittenDiagnostics = internal.mapAttrs (
        _: rewriteDiagnosticIds diagnosticPlan.mapping
      ) diagnosticPlan.additions;
      rewrittenRoots = builtins.map (mapReference diagnosticPlan.mapping) next.roots;
    in
    {
      inherit format version;
      sources = result.sources // sourcePlan.additions;
      diagnostics = result.diagnostics // rewrittenDiagnostics;
      roots = internal.unique (result.roots ++ rewrittenRoots);
    };

  combine =
    reports:
    builtins.foldl' mergeOne {
      inherit format version;
      sources = { };
      diagnostics = { };
      roots = [ ];
    } reports;

  validate = graphInspection;

  withValidation =
    report:
    let
      normalized = normalize report;
    in
    combine [
      normalized
      (validationReport normalized)
    ];

  diagnosticIds = report: builtins.attrNames (normalize report).diagnostics;

  hasSeverity =
    severity: known: id:
    let
      value = known.${id};
    in
    (if builtins.isAttrs value then value.severity or "error" else "error") == severity;

  idsBySeverity =
    severity: report:
    let
      normalized = normalize report;
    in
    builtins.filter (hasSeverity severity normalized.diagnostics) (reachableIds normalized);

  rootIdsBySeverity =
    severity: report:
    let
      normalized = normalize report;
      matchingRoots = builtins.filter (
        root:
        builtins.hasAttr root normalized.diagnostics
        &&
          builtins.any (hasSeverity severity normalized.diagnostics)
            (reachableFrom normalized.diagnostics [ root ]).values
      ) (internal.idsOnly normalized.roots);
    in
    if matchingRoots != [ ] then matchingRoots else idsBySeverity severity normalized;

  errors = idsBySeverity "error";
  warnings = idsBySeverity "warning";
  advice = idsBySeverity "advice";

  hasErrors = report: errors report != [ ];
  hasWarnings = report: warnings report != [ ];

  withRoots =
    roots: report:
    let
      normalized = normalize report;
      validRoots = if builtins.isList roots then internal.idsOnly roots else [ ];
      invalid = !builtins.isList roots || builtins.length validRoots != builtins.length roots;
      selected = normalized // {
        roots = internal.unique validRoots;
      };
    in
    if invalid then
      combine [
        selected
        (fromList [ invalidRootIssue ])
      ]
    else
      selected;
in
{
  inherit
    advice
    combine
    diagnosticIds
    errors
    format
    fromList
    fromWire
    graphLimits
    hasErrors
    hasWarnings
    idsBySeverity
    isWire
    make
    normalize
    reachableIds
    rootIdsBySeverity
    validate
    validationReport
    version
    warnings
    withRoots
    withValidation
    ;

  admissionLimits = admission.limits;
}
