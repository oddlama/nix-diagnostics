{
  admission,
  diagnostic,
  format,
  fromList,
  internal,
  source,
  span,
  version,
}:
let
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

  fromValue =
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

  isValue = hasWireShape;

  jsonLimits.maxBytes = 67108864;

  fromJSON =
    value:
    let
      attemptedText = builtins.tryEval value;
      text =
        if attemptedText.success && builtins.isString attemptedText.value then
          attemptedText.value
        else
          null;
    in
    if text == null then
      invalidWireReport {
        code = "diagnostics::invalid-json";
        message = "diagnostic report JSON must be a string";
        data.kind = "invalid-json";
      }
    else if builtins.stringLength text > jsonLimits.maxBytes then
      invalidWireReport {
        code = "diagnostics::report-limit";
        message = "diagnostic report JSON exceeds the input byte limit";
        data = {
          kind = "report-limit";
          inherit jsonLimits;
        };
      }
    else
      fromValue (builtins.fromJSON text);

in
{
  inherit
    fromJSON
    fromValue
    hasWireShape
    invalidWireReport
    isValue
    jsonLimits
    ;
}
