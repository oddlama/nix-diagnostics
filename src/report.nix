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
    maxDiagnostics = 4096;
    maxEdges = 32768;
    maxDepth = 512;
    maxIssues = 512;
  };

  identity = import ./report/identity.nix { inherit internal source; };
  inherit (identity)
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

  wire = import ./report/wire.nix {
    inherit
      admission
      diagnostic
      format
      fromList
      internal
      source
      span
      version
      ;
  };
  inherit (wire)
    fromJSON
    fromValue
    invalidWireReport
    isValue
    jsonLimits
    ;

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
      fromValue attempted.value;

  toJSON = value: builtins.toJSON (normalize value);

  graph = import ./report/graph.nix {
    inherit
      diagnostic
      fingerprint
      graphLimits
      internal
      normalize
      ;
  };
  inherit (graph)
    graphInspection
    inspectNormalized
    reachableFrom
    reachableIds
    ;

  validationReport = report: fromList (graphInspection report).issues;

  emptyReport = {
    inherit format version;
    sources = { };
    diagnostics = { };
    roots = [ ];
  };

  mergeNormalized =
    result: next:
    let
      sourcePlan = planNamespace "source" { } result.sources next.sources;
      sourceRewritten = internal.mapAttrs (
        _: rewriteDiagnosticSources sourcePlan.mapping
      ) next.diagnostics;
      diagnosticPlan =
        planNamespace "diagnostic" (incomparableDiagnostics result.diagnostics sourceRewritten)
          result.diagnostics
          sourceRewritten;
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

  mergeOne = result: nextValue: mergeNormalized result (normalize nextValue);

  combine =
    reports:
    let
      attempted = builtins.tryEval reports;
      values =
        if attempted.success && builtins.isList attempted.value then
          attempted.value
        else
          [
            (invalidWireReport {
              message = "report combination requires a list of reports";
              data.kind = "invalid-combination";
            })
          ];
    in
    builtins.foldl' mergeOne emptyReport values;

  validate = graphInspection;
  validateOf = inspectNormalized;

  withValidationOf =
    normalized:
    let
      inspection = inspectNormalized normalized;
    in
    if inspection.issues == [ ] then
      normalized
    else
      mergeNormalized (mergeNormalized emptyReport normalized) (fromList inspection.issues);

  withValidation = report: withValidationOf (normalize report);

  diagnosticIds = report: builtins.attrNames (normalize report).diagnostics;

  hasSeverity =
    severity: known: id:
    let
      value = known.${id};
    in
    (if builtins.isAttrs value then value.severity or "error" else "error") == severity;

  # All three severities from one reachability walk, for callers such as `guard`
  # which need every bucket and would otherwise traverse the graph once each.
  severityIdsOf =
    normalized:
    let
      reached = reachableFrom normalized.diagnostics normalized.roots;
      # A relation budget cannot erase direct-root knowledge. Only headers of
      # these already admitted nodes are inspected; no payload/source is read.
      known =
        reached.values
        ++ builtins.filter (
          id: !builtins.hasAttr id reached.seen && builtins.hasAttr id normalized.diagnostics
        ) normalized.roots;
      bySeverity = severity: builtins.filter (hasSeverity severity normalized.diagnostics) known;
    in
    {
      complete = !reached.truncated;
      error = bySeverity "error";
      warning = bySeverity "warning";
      advice = bySeverity "advice";
    };

  severityIds = report: severityIdsOf (normalize report);

  idsBySeverity =
    severity: report:
    let
      result = severityIds report;
    in
    if result.complete then result.${severity} else null;

  # Exact root selection is unknown if any root's severity cannot be decided.
  # Renderers may then conservatively render all roots, never infer absence.
  rootIdsBySeverityOf =
    severity: normalized:
    let
      results = builtins.map (
        root:
        let
          reached = reachableFrom normalized.diagnostics [ root ];
        in
        {
          inherit root;
          matches =
            if !builtins.hasAttr root normalized.diagnostics then
              false
            else if
              hasSeverity severity normalized.diagnostics root
              || builtins.any (hasSeverity severity normalized.diagnostics) reached.values
            then
              true
            else if reached.truncated then
              null
            else
              false;
        }
      ) (internal.idsOnly normalized.roots);
    in
    if builtins.any (result: result.matches == null) results then
      null
    else
      builtins.map (result: result.root) (builtins.filter (result: result.matches) results);

  rootIdsBySeverity = severity: report: rootIdsBySeverityOf severity (normalize report);

  errors = idsBySeverity "error";
  warnings = idsBySeverity "warning";
  advice = idsBySeverity "advice";

  hasSeverityIn =
    severity: report:
    let
      result = severityIds report;
    in
    if result.${severity} != [ ] then
      true
    else if result.complete then
      false
    else
      null;

  hasErrors = hasSeverityIn "error";
  hasWarnings = hasSeverityIn "warning";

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
    fromJSON
    fromList
    fromValue
    graphLimits
    hasErrors
    hasWarnings
    idsBySeverity
    isValue
    jsonLimits
    make
    normalize
    reachableIds
    rootIdsBySeverity
    rootIdsBySeverityOf
    severityIds
    severityIdsOf
    toJSON
    withValidationOf
    validate
    validateOf
    validationReport
    version
    warnings
    withRoots
    withValidation
    ;

  admissionLimits = admission.limits;
  extensionLimits = internal.jsonLimits;
}
