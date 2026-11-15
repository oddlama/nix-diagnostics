# Standalone Nix diagnostics design

> Status: D0/D1 and the initial safety hardening are implemented in the
> standalone `nix-diagnostics` repository. The design was informed by miette 7.6.0
> at revision `e853bbf9bc78bbe0b225995de54a3108d77dcaf8`. The library is
> Quiver-unaware and independently importable; Quiver-specific subjects,
> provenance, and `blockedBy` semantics remain adapters/extensions over this base.
> Foreign admission, graph inspection, source authority, rendering work/output,
> and process behavior are bounded and tested. Straightforward overlapping and
> multiline labels now share source windows with deterministic span rails.

## 1. Objective

Build a standalone pure-Nix diagnostic protocol, construction library, and useful
miette-inspired renderer with a stable JSON-safe report format, source labels,
causes, related diagnostics, suggestions, and deterministic output. Normal Quiver
usage must produce readable multi-line errors directly through Nix; no external
CLI is required. A separate renderer may augment this much later but is never the
baseline UX.

The library is not an exception catcher. It is the explicit result language for
expected validation and composition failures.

Desired properties:

- Depends only on Nix builtins.
- Does not know about contracts, occurrences, roles, rules, or bundles.
- Can be imported directly without the rest of Quiver.
- Keeps diagnostic data independent of rendering policy.
- Supports several source files in one diagnostic.
- Supports accumulated failures and shared causal roots without duplicating
  diagnostic trees.
- Preserves machine-readable data even when rendering is unavailable.
- Never requires source contents or arbitrary payload values to construct a
  diagnostic.
- Makes plain/narratable output a first-class accessibility format, not merely
  graphical output with color disabled.
- Can guard a lazy checked value by throwing one rendered accumulated error, and
  can emit rendered warnings through Nix itself.

The implementation is an independently evaluable standalone flake. It is
Quiver's only product input, has no inputs of its own, and does not import Quiver
implementation modules. A separate `tests/flake.nix` pins nixpkgs for development
tooling; the main flake has no output which reaches it, so downstream input
graphs remain empty even under commands that enumerate every output. The test
suites themselves are flake-free shell runners, so they exercise whichever
evaluator release is under test rather than a pinned one.
Quiver pins the upstream repository and uses an ephemeral
local input override while developing both projects together.

## 2. Lessons from miette

### 2.1 Protocol and renderer separation

Miette's core `Diagnostic` protocol exposes message/display, code, severity,
help, URL, source, labels, related diagnostics, and a diagnostic source. Separate
report handlers render graphical, narrated, debug, or JSON representations.

This separation is the most important design to retain:

```text
producer -> normalized diagnostic/report -> renderer
```

Quiver and third-party libraries construct data. Terminal behavior, color,
terminal width, source loading, and syntax highlighting belong to renderers.

### 2.2 Source access is lazy

Miette's `SourceCode` protocol reads only the span and surrounding context lines
requested by a renderer. A `NamedSource` decorates content with a name and
language. Diagnostics can therefore exist without embedding an entire source file
in every error.

The Nix protocol should likewise use a report-level source registry and labels
which refer to source IDs. A source may embed content or describe where a renderer
can obtain it.

### 2.3 Byte spans are precise but not always available in Nix

Miette uses zero-based UTF-8 byte offsets and lengths. It derives line/column data
while reading source. This is precise for parsers and handles Unicode rendering
correctly when paired with source text.

Pure Nix commonly provides only one-based line/column points through
`builtins.unsafeGetAttrPos`. The protocol must support both coordinate forms and
let a source-aware renderer resolve line/column points to byte spans.

### 2.4 Good rendering is substantial engineering

Miette's graphical renderer handles:

- overlapping context windows
- same-line and multi-line labels
- gutter allocation for crossing spans
- zero-length point labels
- primary labels
- tabs and configurable tab stops
- UTF-8 byte offsets versus terminal display width
- wide and combining Unicode characters
- line and word wrapping
- context lines
- ANSI/RGB/no-color themes
- terminal width, hyperlink, Unicode, and color detection
- causes and related diagnostics
- screen-reader-oriented narrated output

This is roughly a renderer subsystem, not a formatting helper. Quiver does not
copy it line-for-line. The pure-Nix renderer groups labels by source, merges
straightforward overlapping windows, and assigns deterministic span rails while
retaining conservative fallbacks for layouts it cannot present safely. It still
does not attempt terminal detection or perfect Unicode display-width handling.

### 2.5 Miette assumptions which do not fit directly

Miette diagnostics normally have one `SourceCode` value. All labels on that
object apply to that source; related child diagnostics can provide other sources.
Quiver often needs one error with a primary declaration and several candidate or
conflicting declarations in different files. The Nix protocol should therefore
put a source ID on every label.

Miette's diagnostic source follows a mostly linear `std::error::Error` cause
chain. Quiver accumulates errors and may have several computations blocked by one
root cause, or one computation blocked by several causes. A normalized diagnostic
DAG fits better than nested exception objects.

Miette's JSON report is a rendering of its Rust trait protocol. It serializes
causes mostly as strings and assumes one filename. It is useful prior art but is
not sufficient as Quiver's canonical wire format.

Miette's `MietteDiagnostic` dynamic value is intentionally small. Quiver's Nix
producers are dynamic by nature, so the canonical Nix record should directly
support all protocol fields without derive machinery.

## 3. Canonical report format

A report is the serialization and composition boundary:

```nix
{
  format = "nix-diagnostics";
  version = 1;

  sources = {
    "source-0" = {
      name = "config/services.nix";
      language = "nix";
      snippets = "allow"; # allow | location-only

      origin = {
        kind = "file";
        path = "/nix/store/...-source/config/services.nix";
      };

      # Optional. Useful for synthetic/generated sources or portable reports.
      content = null;
    };
  };

  diagnostics = {
    "diagnostic-0" = {
      severity = "error";
      code = "quiver::provider::ambiguous";
      message = "multiple providers match executor";
      url = null;

      labels = [
        {
          source = "source-0";
          span = {
            encoding = "line-column";
            start = { line = 18; column = 5; };
            end = null;
          };
          primary = true;
          snippets = "inherit"; # inherit | allow | location-only
          message = "this occurrence requires exactly one executor";
        }
      ];

      help = [ "bind one explicitly with q.bindings.using" ];
      notes = [ ];
      causes = [ ];
      related = [ ];
      suggestions = [ ];
      tags = [ ];
      context = [ ];

      # Namespaced, JSON-safe producer-specific data ignored by generic renderers.
      data = { };
    };
  };

  roots = [ "diagnostic-0" ];
}
```

`format` and `version` version the serialized diagnostics protocol. This is
separate from bundle and contract versioning. Constructors structurally admit
only bounded JSON values in extension-bearing fields; depth, total nodes,
collection width, and string bytes all have explicit ceilings. A field containing
a function, path, thrown value, oversized structure, or over-deep recursive value
falls back to its empty canonical form. Foreign report registries, protocol field
collections, text, replacements, and embedded sources are bounded before deep
normalization; exceeding those limits produces one bounded
`diagnostics::report-limit` error. This avoids depending on `tryEval` to catch
every evaluator type error and keeps normalized reports serializable by
construction.

### 3.1 Diagnostics as a graph

`diagnostics` is an attrset keyed by report-local diagnostic ID. `roots` controls
which diagnostics are rendered as top-level reports. Active diagnostics are the
transitive closure of those roots through `causes` and `related`; unreachable
registry entries neither block guarded values nor render, but validation exposes
them for inspection. `causes` and `related` contain IDs, not nested records.

The causal subgraph must be acyclic. The complete relation graph is not a DAG:
cycles made only from `related` edges are valid, and renderers guard their own
traversal accordingly.

This permits:

- one root cause shared by several blocked computations
- deduplication without message-based heuristics
- cycle validation
- compact serialization
- deterministic traversal

Report-local IDs are non-empty strings of at most 256 bytes. Native empty or
oversized IDs fall back to generated IDs; foreign wire reports with invalid keys
or roots are rejected during admission. A simple `reports.fromList` helper may
assign positional report-local IDs when no edges are needed. Semantic producers such as Quiver should assign stable IDs from
the producing validator/rule invocation, subject, code, and local ordinal. A
message string is never identity. Conflicting explicit IDs inside one report are
protocol errors: unlike report combination, there is no enclosing scope which can
unambiguously rewrite references to one of the duplicate entries.

Native constructors and foreign admission are separate boundaries. `report.make`
and `report.fromList` construct reports from native diagnostic values. Native
normalization is deliberately permissive and lossy: malformed fields fall back to
canonical placeholders or empty values so construction remains bounded and
JSON-safe, but that repair does not synthesize a companion protocol diagnostic.
Visible placeholders expose some repairs; an empty fallback may be
indistinguishable from intentional empty input, so native laundering has no
general in-band detection mechanism. `report.fromValue` admits an already decoded
protocol value, while `report.fromJSON` applies a document byte limit, decodes
syntactically trusted JSON, and then uses the same admission path. Nix JSON parser
failures are not reliably catchable, so `fromValue` remains the robust semantic
boundary after an external or otherwise trusted decoder. `report.toJSON`
serializes normalized reports. Malformed
foreign entries become explicit protocol diagnostics rather than trusted marker
values. Unknown protocol fields are discarded; JSON-safe producer extensions
survive only under namespaced `data`.

Structural normalization does not eagerly reject dangling IDs because partial
reports may be combined with the diagnostics they reference. At a closed
boundary, `report.validate` detects dangling active roots/edges, missing sources
referenced by labels/context/suggestion edits, and returns causal cycle witnesses; it need not enumerate every elementary cycle. `report.withValidation`
turns those findings into ordinary protocol diagnostics,
and `guard` applies that validation unconditionally at its closed boundary. Renderers independently retain
missing-edge, cycle, and depth guards for malformed foreign reports.

### 3.2 Severity and classification

Canonical severity values initially match miette:

```text
error
warning
advice
```

Deprecation, security, experimental status, and similar classifications are
`tags`, not additional severities. A deprecation is normally a warning or advice
diagnostic tagged `deprecated`.

`code` is a stable, namespaced string. Human messages may improve without
changing the code. Machines should match codes and structured `data`, not English
text.

### 3.3 Causes, related diagnostics, notes, and context

- `causes`: diagnostics whose failure causally explains this diagnostic.
- `related`: useful sibling diagnostics which are not a cause chain.
- `notes`: additional explanatory text attached to this diagnostic.
- `help`: actionable remediation text.
- `context`: producer-supplied operation frames, each optionally carrying a
  normalized source/span or label reference plus bounded JSON-safe fields.
  Renderers show the frame's `message` and the location of its source/span or
  label; a frame carrying only a location is described by that location. The
  remaining fields are machine-readable data and are not rendered.

Quiver maps a blocked computation's `blockedBy` IDs to generic causal edges and
also retains the explicit relation in namespaced `data.quiver` if tooling needs to
distinguish blocking from another kind of cause.

Do not flatten these relations into one preformatted string.

### 3.4 Suggestions and edits

The protocol normalizes structured suggestions even though automatic application
comes later:

```nix
{
  message = "select this provider explicitly";
  applicability = "maybe"; # machine | maybe | manual
  edits = [
    {
      source = "source-0";
      span = /* replace this span */;
      replacement = "...";
      expectedHash = "<sha256>";
    }
  ];
}
```

`suggestion.make` normalizes applicability and `suggestion.edit` retains source
descriptors until report construction, where they are registered and replaced by
report-local IDs. It also normalizes spans/replacements and admits only SHA-256
expected hashes. Requested `machine` applicability is downgraded to `maybe` when
there are no edits or any edit lacks an expected hash. Graphical and narrated
renderers show bounded applicability, location, and replacement previews; compact
rendering retains only the summary. A preview resolves an edit's span against
source content only when the source's snippet policy permits reading it and the
edit's own `expectedHash` still matches that content; otherwise it degrades to
the edit's declared byte location rather than pointing at a stale position.
Rendering never applies an edit. An editing
tool must validate every expected hash
against current content before applying machine edits and must reject overlapping edits unless it defines an
explicit ordering policy.

## 4. Sources and spans

### 4.1 Source registry

A source entry has:

- report-local source ID
- human display name
- optional language identifier
- optional embedded content
- optional origin descriptor
- optional content hash for stale-source detection

Origin kinds may eventually include `file`, `store-file`, `generated`, and
`virtual`. Generic Nix producers should not assume a renderer can read arbitrary
host paths. Portable CI reports may embed bounded source text; interactive tools
may resolve file origins lazily. `snippets = "location-only"` suppresses source
text for a whole sensitive source; labels may independently further restrict
snippet permission. Location-only sources omit both embedded content and its hash
from the normalized wire report, which avoids renderer bypasses and low-entropy
secret leakage through fingerprints.

Native labels, suggestion edits, and structured contexts accept either source
descriptors or explicitly registered source IDs. Report construction collects all
descriptors before replacing them with IDs, including sources used only by edits
or context frames. Source IDs are report-local references, not Quiver identity.
Combining reports deduplicates compatible sources and deterministically renames conflicting IDs,
rewriting labels, suggestion edits, and known context references. Diagnostic-ID
collisions use the same rule and rewrite roots, causes, and related edges. Opaque
namespaced extension data is never heuristically rewritten.

Deduplicating a diagnostic requires comparing values whose own cause and related
references have already been rewritten, which the renaming plan has not decided
yet. An entry whose references are about to be renamed is therefore not
comparable and never deduplicates: the set of such entries is seeded with those
which already differ and grown through inbound references until it settles.
Growth is monotone over a finite key set, so it terminates, and
over-approximating costs deduplication rather than correctness. Comparing
unrewritten values instead would merge two structurally identical parents whose
causes differ, silently orphaning one cause and re-attributing its parent.

### 4.2 Span forms

Parser/tool-generated spans use zero-based UTF-8 bytes:

```nix
{
  encoding = "utf8-bytes";
  offset = 128;
  length = 14;
}
```

Pure-Nix positions use one-based lines and columns, matching Nix diagnostics and
`unsafeGetAttrPos`:

```nix
{
  encoding = "line-column";
  start = { line = 18; column = 5; };
  end = null; # a point when no range is known
}
```

When `end` exists it is exclusive. Zero-length byte spans and line/column points
are valid and render as carets.

The renderer validates both start and exclusive-end bounds, including line
columns and `offset + length` for byte spans. An invalid or partially out-of-bounds
span must not crash report rendering; it produces a note and renders the
diagnostic without a misleading snippet.

### 4.3 Attrset provenance helper

The standalone library can provide a helper around:

```nix
builtins.unsafeGetAttrPos name attrs
```

which returns either a source plus point span or `null`. It must not throw when a
position is unavailable. Quiver captures these positions while traversing root
declarations, bundle attr paths, contract schemas, and rule attr paths.

Function call sites and complete expression ranges generally require parser
augmentation. Source positions are provenance, never identity.

## 5. Nix construction API

The exact names remain subject to a prototype. The shape should be focused and
pipe-friendly:

```nix
diagnostics.error {
  code = "example::invalid";
  message = "the value is invalid";
}
|> diagnostics.diagnostic.withLabel (
  diagnostics.label.primary {
    source = source.id;
    span = diagnostics.span.point {
      line = 4;
      column = 9;
    };
    message = "invalid value";
  }
)
|> diagnostics.diagnostic.withHelp "choose a positive value"
```

Likely namespaces:

```text
diagnostics.error / warning / advice
diagnostics.diagnostic.*
diagnostics.label.primary / secondary
diagnostics.span.bytes / range / point / fromAttrPos
diagnostics.source.file / inline / generated
diagnostics.report.fromList / combine / normalize
diagnostics.render.plain
diagnostics.schema
```

Combinators return new immutable values. Constructors fill all normalized list
fields so consumers need not repeatedly test attribute presence.

The generic library does not include Quiver subjects. Quiver adds helpers such as:

```nix
quiverDiagnostics.forOccurrence occurrence
diagnostic |> quiverDiagnostics.blockedBy causes
```

which populate standard cause edges and `data.quiver`.

## 6. Failure boundaries and Nix limitations

`builtins.tryEval` reports only `{ success, value }`. It does not expose the
caught Nix exception's message, source snippets, or trace, and some evaluator type
errors are not catchable at all (for example, attempting to serialize a function
with `builtins.toJSON` on the tested Nix version). Therefore:

- Expected validation failures must be explicit diagnostics.
- A throwing custom callback may be caught and replaced with a generic
  implementation-failure diagnostic carrying the framework context known before
  the call.
- Pure Nix cannot faithfully reproduce the original exception text after catching
  it.
- An outer process test/CLI harness can capture stderr and `--show-trace` for an
  uncaught evaluator failure and present it as a separate crash report.
- `builtins.addErrorContext` improves uncaught checked-output and framework traces,
  but does not implement accumulated diagnostics.

The standalone library should not claim to convert arbitrary Nix exceptions into
rich diagnostics. Its value comes from making expected errors explicit and
renderable.

## 7. Pure-Nix rendering and direct error UX

### 7.1 Checked-value guard

Quiver users must not need a wrapper CLI to see diagnostics. The standalone
library provides a lazy guard conceptually like:

```nix
diagnostics.guard {
  inherit report value;
  renderOptions.sourceLoading = "embedded-only";
}
```

It inspects only normalized diagnostic severities and causal roots:

- If errors exist, it throws one multi-line rendered report.
- If graph validation is incomplete, it rejects authorization with a rendered
  report, without converting unknown validity into a configuration error.
- Only after complete graph validation and a complete error-free severity check
  does it emit accumulated warnings through `builtins.warn` and return the
  still-lazy value.
- Advice is retained in the report and may be emitted with warnings according to
  explicit render policy.

Quiver's `report.checked` uses this guard. The guard sits outside the checked
value's top-level thunk, so selecting any checked field first evaluates diagnostic
status without forcing unrelated payload fields. Consequently any ordinary
downstream consumer which forces checked output receives the nice accumulated
error directly from Nix. `report.diagnostics` remains available for tools and
debugging without throwing.

Rendering should not obscure the original diagnostics. `safeRender` fully forces
a normal rendering attempt inside `builtins.tryEval`; for catchable source-reading
or renderer failures it falls back to a tiny source-free renderer using only root
codes and messages, then to a constant message if that fallback also fails. Since
`tryEval` is not a universal exception boundary, normalized report constructors
also structurally exclude functions, paths, thrown values, and over-deep recursive
extension data before rendering. The guarantee applies to the library's admitted
protocol values, not to arbitrary hostile renderer functions or evaluator bugs.

A local Nix 2.31 spike confirms that `throw` preserves multi-line Unicode source
layouts, with Nix adding its own outer `error:` and evaluation context. A rendered
message such as:

```text
[provider.ambiguous] multiple providers match executor
  --> config/services.nix:18:5
   |
18 |     apps.blog = contracts.app { };
   |     ^^^^^^^^^ requires exactly one executor
   |
   = help: bind one explicitly
```

appears in that shape beneath Nix's normal throw frame, whose own `error:` prefix
supplies the top-level severity. The throw-oriented profile therefore begins with
`[code] message` rather than redundantly printing `error: error[...]`.
`builtins.addErrorContext` can add useful Quiver operation frames above it. Nix
may strip or process ANSI escapes in thrown errors, so checked-value guards remain
colorless by default. Direct string consumers and the showcase may explicitly
select ANSI styling.

### 7.2 Renderer modes and options

The pure-Nix renderer is a primary implementation, not a fallback. It should
provide deterministic profiles:

```text
default     source snippets, Unicode drawing, no color or file reads
ansi        source snippets with explicit ANSI color
ascii       source snippets with ASCII-only drawing
narrated    linear screen-reader/CI-oriented descriptions
compact     codes and messages without source excerpts
files       trusted declared-file loading, with optional ANSI variant
```

Options are explicit because pure evaluation cannot inspect terminal capabilities:

```nix
{
  mode = "graphical";        # graphical | narrated | compact
  charset = "unicode";       # unicode | ascii
  color = "never";           # never | ansi
  width = 120;                # explicit; never terminal-detected
  contextLines = 1;
  snippets = true;
  sourceLoading = "embedded-only"; # embedded-only | declared-files
  tabWidth = 4;
  rootIds = null;             # optional explicit root selection
  throwStyle = false;         # omit the severity prefix on the first root
  maxDiagnostics = 100;
  maxRenderedDiagnostics = 500; # global roots + nested relations
  maxOutputBytes = 1048576;      # complete rendered report
  maxRelatedDepth = 16;
  maxLabelsPerDiagnostic = 64;
  maxRelationsPerDiagnostic = 128;
  maxNotesPerDiagnostic = 32;
  maxHelpPerDiagnostic = 32;
  maxContextsPerDiagnostic = 64;
  maxSuggestionsPerDiagnostic = 32;
  maxSuggestionEditsPerSuggestion = 8;
  maxSourceLines = 24;
  maxLineBytes = 4096;
  maxTextBytes = 8192;
  maxUnderline = 120;
}
```

Every option is normalized against the selected profile, and an unrecognized
value falls back to that profile rather than to the more permissive setting.
`sourceLoading` is the case that matters: anything other than the exact string
`declared-files` means `embedded-only`, so a typo withholds file-read authority
instead of granting it.

Foreign admission and graph validation are bounded by separately exported hard
limits. Admission bounds registry and field sizes before normalization; graph
limits cover active diagnostics, edges, causal depth, and findings. Reaching a
limit stops the traversal and reports `diagnostics::graph-limit` instead of
allowing validation itself to exhaust the evaluator. That issue is a warning:
an exhausted budget means validation is incomplete, not that the report is
invalid. A guard nevertheless rejects incomplete validation: uncertainty cannot
authorize output. The former policy allowing such guards to pass was unsound.

Severity queries must preserve direct-root knowledge independently of the edge
budget. `severityIds` / `severityIdsOf` return known active `error`, `warning`,
and `advice` ID lists plus `complete`; incomplete lists are explicit lower
bounds. `hasErrors` / `hasWarnings` return true for a known match, false only
for proven absence, otherwise null. Exact-list queries (`errors`, `warnings`,
`advice`, `reachableIds`, and `rootIdsBySeverity`) return null on an undecidable
answer. Validation's `unreachable` is likewise null when reachability is
incomplete: unvisited nodes are not proven unreachable. Renderers may fall back
to all roots when severity-based root selection is unknown; selection is
presentation, never authorization. Native `validateOf` and `guardOf` skip only
re-admission of already-normalized constructor output, never graph validation.
The guard's normal renderer path uses that same admitted report; it must not
replace valid native output with a foreign-admission limit error while warning.

Reachability processes FIFO batches in bounded call-depth chunks. These preserve
breadth-first order and the same diagnostic/edge/step allowances while avoiding
native stack overflow and repeated copying of a wide pending-edge list.

The three limit families protect different boundaries. Generous admission limits
stop mechanically generated or decoded pathological structures before deep
normalization. Graph limits bound recursive traversal and issue explosion.
Renderer limits protect terminals and logs from flooding and are therefore the
only limits expected to produce ordinary omission messages. Options are
normalized and clamped; global diagnostic-count and byte budgets are consumed
sequentially across roots and nested relations, preventing a highly shared or
branching graph from expanding exponentially or producing unbounded output. The
byte budget is exact rather than approximate: the trailing omission line is
reserved before rendering begins, and a marker explaining that output stopped is
itself emitted only if the remaining budget covers it. Messages, codes,
notes, help, context, suggestion summaries, URLs, and label text have individual
byte limits in addition to collection limits. Single-line rendered fields and source
rows neutralize terminal and directional control characters. Byte ceilings never
split a UTF-8 sequence: ASCII text is clipped normally, while oversized non-ASCII
text which cannot be clipped safely in pure Nix becomes an explicit bounded
omission. The source window is shifted when necessary so a line cap never removes
the labeled line, long ASCII lines are clipped around the labeled column, and
truncated collections/source windows state how many entries were omitted.

### 7.3 Source rendering algorithm

A useful renderer is feasible with builtins:

1. Resolve only sources referenced by labels selected for rendering.
2. Read embedded content or an allowed file/store path with `builtins.readFile`.
3. Split and cache source lines once per source in a shared lazy attrset.
4. Convert known line/column points or byte spans into source line ranges.
5. Group labels by source and merge overlapping or adjacent context windows when
   the configured source-line budget permits it.
6. Sort labels by location, allocate bounded deterministic rails, and distinguish
   primary spans with heavy rails/underlines from secondary spans with light ones.
7. Treat end coordinates as exclusive, preserve both endpoints of long multiline
   spans, and state how many interior/context lines were omitted.
8. Conservatively fall back to separate snippets for invalid spans, restricted
   snippets, or start lines whose horizontal clipping would make merged markers
   ambiguous. That last decision compares the prepared rows a merged layout
   would actually emit rather than predicting clipping from a raw byte length,
   so tab expansion and a narrow configured line cap are both accounted for.
9. Render additional source groups/windows under the same diagnostic, then
   traverse causes and related diagnostics with visited/depth guards.
10. Append notes, help, URLs, and bounded structured suggestion edit previews.

Rail batches are bounded so an unusually label-dense window cannot consume the
entire configured terminal width. The layout is intentionally deterministic
rather than globally optimal; it does not try to minimize crossing rails as a
full terminal UI would.

Source content is read only from normalized source descriptors and only when
source/label snippet policy allows it. Every consumer which resolves a source —
label rendering, merged layouts, and suggestion edit previews alike — goes
through one resolution helper, so no renderer can load content the policy
withholds. A declared path is foreign data and may not be a usable absolute
path, so its shape is checked before it is probed; `builtins.pathExists` raises
an error `tryEval` cannot catch on a relative or empty string. `builtins.readFile`
raises one on a directory, so an existing path is read only as a regular file or
a symlink to one. The default renderer and guard admit only
embedded content. Reading a declared file origin is an explicit authority granted
by a trusted caller through renderer or guard options; a wire report can never
grant that authority to itself. A declared source hash is a lowercase SHA-256
digest and is verified
before rendering any excerpt. Diagnostic rendering never scans arbitrary
Quiver payloads. Missing, unreadable, stale, sensitive, or out-of-bounds sources
degrade to a location-only line plus a note; they never mask the original
diagnostic with another throw. Source reads themselves occur behind a caught
boundary and parsed source lines are shared across all labels for that source.

### 7.4 Honest pure-Nix limitations

Pure Nix can still produce output far better than an incidental evaluator type
error, but it cannot perfectly implement every terminal concern:

- no terminal width/capability detection; width and ANSI color are explicit policy
- no guarantee that ANSI survives Nix-thrown errors, so guards default to no color
- `builtins.stringLength` and substring offsets are byte-oriented
- exact visual alignment before tabs, combining characters, emoji, and East Asian
  wide characters is difficult without Unicode width tables
- no source syntax highlighting initially
- complete expression spans are unavailable from `unsafeGetAttrPos`

The renderer therefore avoids unsafe byte truncation, neutralizes control
characters, expands tabs according to a fixed documented policy where possible,
and always offers narrated/location-only output when precise carets are
unavailable. Imperfect caret placement on exotic
Unicode is preferable to discarding the source location entirely.

### 7.5 Tests for the Nix renderer

Golden tests should cover:

- zero-length points
- single and overlapping labels on one line
- merged nearby windows and separate distant windows
- nested and crossing multi-line ranges, including exclusive ends
- long ranges whose interior is omitted while both endpoints remain visible
- primary/secondary rail distinctions in Unicode, ASCII, and ANSI profiles
- several source files in one diagnostic
- CRLF, and content ending in a newline without a phantom final line
- rows free of trailing whitespace
- tabs
- Unicode source before/inside a label
- long lines without unsafe byte truncation
- missing/stale source files
- malformed/out-of-bounds spans
- nested/shared causes and cycle guards
- Unicode, ASCII, narrated, and compact profiles
- output limits and omission summaries
- exact rendering as a `throw` and as `builtins.warn`

### 7.6 Optional future augmentation

An external renderer may later consume the same report for color, hyperlinks,
syntax highlighting, or more exact Unicode layout. It is optional tooling, not a
required path for readable Quiver failures. The canonical protocol and default
Quiver usage must remain fully useful in pure Nix.

Likewise, `rnix` may later enrich point positions into byte ranges, but evaluated
provenance and the Nix renderer remain functional without it.

## 8. Quiver integration

Quiver uses the standalone protocol for every expected error. Its namespaced data
may add:

```nix
data.quiver = {
  subject = {
    occurrence = [ /* structured identity */ ];
    role = null;
    port = null;
    field = null;
  };

  producer = {
    bundle = /* canonical bundle metadata */;
    rule = null;
    validator = null;
  };

  blockedBy = [ /* diagnostic IDs */ ];
  provenance = [ /* structural provenance IDs */ ];
};
```

The standalone renderer ignores this safely. Quiver-aware Nix rendering helpers
and optional tooling can use it for causal explanations, filtering, and graph
navigation.

Diagnostic report construction must remain available even when checked Quiver
outputs are blocked. The report's roots should normally suppress redundant
cascades while preserving blocked diagnostics and causal edges for inspection.

## 9. Implementation slices

### D0: protocol spike (implemented)

- Finalize normalized diagnostic/source/span/report data shapes.
- Implement smart constructors and normalization.
- Implement report graph validation and combination.
- Prove no successful payload is forced merely to collect diagnostics.

### D1: source and direct Nix rendering (implemented)

- Inline and file source descriptors.
- `unsafeGetAttrPos` point helper.
- Byte and line/column span validation.
- Deterministic Unicode, ASCII, narrated, and compact profiles.
- Checked-value guard using `throw` and warning emission through `builtins.warn`.
- Bounded foreign admission, source/rendering limits, and graceful degradation.
- Structured edits, source hashes, and stale-source checks.
- Expression and process tests for labels, multiple sources, causes, related
  errors, malformed spans, thrown output, and warnings.

### D2: downstream accumulating-validation integration (implemented in Quiver)

- Quiver validation values carry lists/IDs of standalone diagnostics.
- Applicative collection accumulates independent failures.
- Blocked results retain cause IDs.
- Primitive Quiver types use this path for admission errors.

This is an integration slice in the consuming Quiver repository, not standalone
runtime code or a dependency from `nix-diagnostics` back into Quiver.

### D3: advanced pure-Nix rendering (in progress)

- Implemented: merged straightforward overlapping context windows.
- Implemented: deterministic same-line, nested, and multi-line span rails with
  primary/secondary distinctions and endpoint-preserving omissions.
- Implemented: bounded suggestion applicability, location, and replacement
  previews.
- Implemented: an isolated-process profiling harness for wide reports, deep
  chains, shared DAGs, and source-heavy diagnostics across construction,
  admission, validation, rendering, and guarding phases.
- Add Quiver-aware causal summaries.
- Record comparative Nix/Lix distributions and tune limits only when measurements
  justify it.

### D4: optional enrichment

- Optional `rnix` source range enrichment.
- Optional external color/syntax-highlight renderer if useful.

D0 and D1 precede the Quiver walking skeleton. D2 is implemented downstream in
Quiver while this repository remains Quiver-unaware. D3 can evolve alongside
Quiver; readable direct Nix errors do not wait for optional process tooling.

## 10. Remaining questions

The initial spike settled several protocol mechanics: canonical reports are
ID-keyed, constructors accept lists, anonymous IDs are positional, conflicting
report-local IDs are rewritten during combination, and malformed graph structure
is validated at closed boundaries rather than during partial assembly.

Remaining questions are:

1. Stable Quiver producer-assigned ID conventions.
2. Whether file sources should optionally embed bounded content in portable test
   reports rather than remain lazy origins.
3. Whether `help` should gain structured records after version 1.
4. Whether context frames remain lightweight records or eventually become
   diagnostics/labels.
5. Whether later workloads need globally optimized crossing-rail layouts rather
   than the current deterministic bounded layout.
6. Whether observed workloads require changing default admission, graph, output,
   or warning/advice policy.
