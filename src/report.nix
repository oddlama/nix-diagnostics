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

  identity = import ./report/identity.nix { inherit internal source; };
  inherit (identity)
    assignEntries
    assignEntriesStrict
    fingerprint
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

  graph = import ./report/graph.nix {
    inherit
      diagnostic
      fingerprint
      graphLimits
      internal
      normalize
      ;
  };
  inherit (graph) graphInspection reachableFrom reachableIds;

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
