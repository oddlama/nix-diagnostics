{
  diagnostic,
  fingerprint,
  graphLimits,
  internal,
  normalize,
}:
let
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

  reachableIdsIn = report: (reachableFrom report.diagnostics report.roots).values;

  reachableIds = reportValue: reachableIdsIn (normalize reportValue);

  # Normalization is idempotent but not free, so callers holding a normalized
  # report inspect it directly instead of re-admitting it.
  inspectNormalized =
    report:
    let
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
      # Grouping once keeps cycle detection linear in the edge count; scanning
      # the edge list per visited node made it quadratic.
      causeAdjacency = builtins.groupBy (edge: edge.from) (
        builtins.filter (edge: edge.relation == "cause" && builtins.hasAttr edge.to known) relationEdges
      );
      neighbors = id: builtins.map (edge: edge.to) (causeAdjacency.${id} or [ ]);
      walk =
        state: stack: id:
        let
          cycleStart = internal.indexOf id stack;
        in
        # Once the depth budget is exhausted validation is already reported as
        # incomplete, so descending again from every remaining root only repeats
        # the same truncated traversal.
        if state.depthLimitReached then
          state
        else if cycleStart != null then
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
        # Reaching a traversal budget means validation is incomplete, not that
        # the report is invalid. Blocking here would turn an otherwise clean
        # report into a thrown error purely because its graph is large.
        diagnostic.identify id (
          diagnostic.warning {
            code = "diagnostics::graph-limit";
            message = "diagnostic graph exceeds validation safety limits; validation is incomplete";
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

  graphInspection = reportValue: inspectNormalized (normalize reportValue);

in
{
  inherit
    graphInspection
    inspectNormalized
    reachableFrom
    reachableIds
    reachableIdsIn
    ;
}
