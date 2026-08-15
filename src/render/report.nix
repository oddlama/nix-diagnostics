{
  internal,
  profiles,
  reportLib,
  sourceRenderer,
}:
let
  mergeOptions = base: overrides: base // (if builtins.isAttrs overrides then overrides else { });

  headline =
    options: topLevel: diagnostic:
    let
      severity = internal.safeString "error" (diagnostic.severity or "error");
      code = internal.safeString "diagnostics::uncoded" (diagnostic.code or "diagnostics::uncoded");
      message = internal.safeString "invalid diagnostic message" (
        diagnostic.message or "invalid diagnostic message"
      );
      codeSuffix = if code == "" then "" else "[${code}]";
    in
    if options.throwStyle && topLevel then
      "${if code == "" then "" else "[${code}] "}${message}"
    else
      "${severity}${codeSuffix}: ${message}";

  renderSuggestion =
    suggestion:
    if builtins.isAttrs suggestion then
      "  = suggestion: ${
          internal.safeString "suggested change" (suggestion.message or "suggested change")
        }"
    else
      "  = suggestion: suggested change";

  renderText = kind: value: "  = ${kind}: ${internal.safeString "invalid ${kind}" value}";

  renderDiagnostic =
    {
      report,
      options,
      id,
      depth ? 0,
      visited ? { },
      topLevel ? false,
    }:
    if depth > options.maxRelatedDepth then
      "... diagnostic relation depth limit reached"
    else if builtins.hasAttr id visited then
      "... diagnostic cycle to ${id}"
    else if !builtins.hasAttr id report.diagnostics then
      "[diagnostics::missing] referenced diagnostic ${id} is missing"
    else if !builtins.isAttrs report.diagnostics.${id} then
      "[diagnostics::invalid-diagnostic] diagnostic ${id} is malformed"
    else
      let
        diagnostic = report.diagnostics.${id};
        nextVisited = visited // {
          "${id}" = true;
        };
        labels = builtins.map (
          value:
          let
            attempted = internal.forceTry (
              sourceRenderer.render {
                inherit report options;
                label = value;
              }
            );
          in
          if attempted.success then attempted.value else "  --> <source>\n     = label rendering unavailable"
        ) (diagnostic.labels or [ ]);
        notes = builtins.map (renderText "note") (diagnostic.notes or [ ]);
        help = builtins.map (renderText "help") (diagnostic.help or [ ]);
        safeUrl = internal.safeString null (diagnostic.url or null);
        url = if safeUrl == null then [ ] else [ "  = more information: ${safeUrl}" ];
        suggestions = builtins.map renderSuggestion (diagnostic.suggestions or [ ]);
        contexts = internal.concatMap (
          value:
          let
            direct = internal.safeString null value;
            nested = if builtins.isAttrs value then internal.safeString null (value.message or null) else null;
            message = if direct != null then direct else nested;
          in
          if message == null then [ ] else [ "  = context: ${message}" ]
        ) (diagnostic.context or [ ]);
        causes = builtins.map (
          cause:
          "caused by:\n"
          + internal.indent "  " (renderDiagnostic {
            inherit report options;
            id = internal.safeString "<invalid-reference>" cause;
            depth = depth + 1;
            visited = nextVisited;
          })
        ) (diagnostic.causes or [ ]);
        related = builtins.map (
          item:
          "related:\n"
          + internal.indent "  " (renderDiagnostic {
            inherit report options;
            id = internal.safeString "<invalid-reference>" item;
            depth = depth + 1;
            visited = nextVisited;
          })
        ) (diagnostic.related or [ ]);
      in
      builtins.concatStringsSep "\n" (
        [ (headline options topLevel diagnostic) ]
        ++ labels
        ++ contexts
        ++ notes
        ++ help
        ++ url
        ++ suggestions
        ++ causes
        ++ related
      );

  selectRootIds = options: report: options.rootIds or report.roots;

  renderWith =
    profile: overrides: value:
    let
      report = reportLib.normalize value;
      options = mergeOptions profile overrides;
      requested = selectRootIds options report;
      selected = internal.take options.maxDiagnostics requested;
      rendered = builtins.genList (
        index:
        renderDiagnostic {
          inherit report options;
          id = internal.safeString "<invalid-root>" (builtins.elemAt selected index);
          topLevel = options.throwStyle && index == 0;
        }
      ) (builtins.length selected);
      omitted = builtins.length requested - builtins.length selected;
    in
    builtins.concatStringsSep "\n\n" (
      rendered
      ++ (if omitted > 0 then [ "... ${toString omitted} additional diagnostics omitted" ] else [ ])
    );

  default = renderWith profiles.default { };
  ascii = renderWith profiles.ascii { };
  narrated = renderWith profiles.narrated { };
  compact = renderWith profiles.compact { };

  custom = options: value: renderWith profiles.default options value;

  forThrow =
    value:
    let
      normalized = reportLib.normalize value;
      roots = reportLib.rootIdsBySeverity "error" normalized;
    in
    renderWith profiles.default {
      throwStyle = true;
      rootIds = roots;
    } normalized;

  forWarning =
    {
      includeAdvice ? false,
    }:
    value:
    let
      normalized = reportLib.normalize value;
      roots =
        reportLib.rootIdsBySeverity "warning" normalized
        ++ (if includeAdvice then reportLib.rootIdsBySeverity "advice" normalized else [ ]);
    in
    renderWith profiles.default {
      throwStyle = true;
      rootIds = internal.unique roots;
    } normalized;

  emergency =
    value:
    let
      normalized = reportLib.normalize value;
      errors = reportLib.errors normalized;
      selected = if errors == [ ] then normalized.roots else errors;
    in
    builtins.concatStringsSep "\n" (
      builtins.map (
        id:
        if builtins.hasAttr id normalized.diagnostics then
          let
            diagnostic = normalized.diagnostics.${id};
          in
          if builtins.isAttrs diagnostic then
            "[${internal.safeString "diagnostics::uncoded" (diagnostic.code or "diagnostics::uncoded")}] ${
              internal.safeString "invalid diagnostic message" (
                diagnostic.message or "invalid diagnostic message"
              )
            }"
          else
            "[diagnostics::invalid-diagnostic] diagnostic ${id} is malformed"
        else
          "[diagnostics::missing] referenced diagnostic ${id} is missing"
      ) selected
    );

  safe =
    renderer: value:
    let
      attempted = internal.forceTry (renderer value);
      fallback = if attempted.success then null else internal.forceTry (emergency value);
    in
    if attempted.success then
      attempted.value
    else if fallback.success then
      fallback.value
    else
      "[diagnostics::render-failed] diagnostic rendering failed";

  safeDefault = safe default;
  safeThrow = safe forThrow;
  safeWarning = options: value: safe (forWarning options) value;
in
{
  inherit
    ascii
    compact
    custom
    default
    emergency
    forThrow
    forWarning
    narrated
    renderDiagnostic
    safe
    safeDefault
    safeThrow
    safeWarning
    ;
}
