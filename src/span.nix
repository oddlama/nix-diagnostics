{ internal, source }:
let
  normalizePosition = position: {
    line = internal.max 1 (internal.safeInt 1 (position.line or 1));
    column = internal.max 1 (internal.safeInt 1 (position.column or 1));
  };

  point = position: {
    encoding = "line-column";
    start = normalizePosition (internal.safeAttrs { } position);
    end = null;
  };

  range =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
      start = normalizePosition (internal.safeAttrs { } (attrs.start or { }));
      requestedEnd = normalizePosition (internal.safeAttrs start (attrs.end or start));
      endBeforeStart =
        requestedEnd.line < start.line
        || (requestedEnd.line == start.line && requestedEnd.column < start.column);
      end = if endBeforeStart then start else requestedEnd;
    in
    {
      encoding = "line-column";
      inherit start end;
    };

  bytes =
    specification:
    let
      attrs = internal.safeAttrs { } specification;
    in
    {
      encoding = "utf8-bytes";
      offset = internal.max 0 (internal.safeInt 0 (attrs.offset or 0));
      length = internal.max 0 (internal.safeInt 0 (attrs.length or 0));
    };

  normalize =
    value:
    let
      attempted = builtins.tryEval value;
    in
    if !attempted.success || !builtins.isAttrs attempted.value then
      point { }
    else if internal.safeString null (attempted.value.encoding or null) == "utf8-bytes" then
      bytes attempted.value
    else
      let
        start = attempted.value.start or attempted.value;
        end = attempted.value.end or null;
      in
      if end == null then point start else range { inherit start end; };

  fromPosition = point;

  locationFromAttr =
    name: attrs:
    let
      attempted = builtins.tryEval (builtins.unsafeGetAttrPos name attrs);
      position = if attempted.success then attempted.value else null;
    in
    if position == null || !builtins.isAttrs position then
      null
    else
      {
        source = source.fromPosition position;
        span = fromPosition position;
      };
in
{
  inherit
    bytes
    fromPosition
    locationFromAttr
    normalize
    point
    range
    ;
}
