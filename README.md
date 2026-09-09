# nix-diagnostics

**WARNING: This library is usable, but its protocol and API are still
experimental. Until the first standalone release there may be breaking changes
at any time.**

The minimum supported Nix release is 2.24. CI targets Nix 2.24.14 and 2.31.3;
current Lix runs the pipe-free process suite while the test-support subflake uses
upstream Nix for expression tests. The library itself uses no experimental syntax.

`nix-diagnostics` is a builtins-only diagnostics protocol and source-aware
renderer for pure Nix. It lets libraries accumulate structured errors, warnings,
source labels, causes, and suggestions before deciding whether evaluation should
continue.

The resulting report can be inspected as JSON, rendered directly during normal
Nix evaluation, or attached to a lazy value which throws a readable combined
error when used. No wrapper CLI is required, because `throw "something went
wrong"` can only carry a project so far.

- 🧱 **Structured and versioned reports** instead of preformatted error strings
- 📍 **Multiple labeled sources per diagnostic**, using byte spans or Nix-style
  line and column positions
- 🌳 **Causes and related diagnostics** represented as a validated graph
- 🖨️ **ANSI-color, Unicode, ASCII, narrated, and compact rendering** implemented
  in pure Nix
- 🧺 **Accumulated errors and warnings** with a lazy checked-value guard
- 🔒 **Location-only sources** which do not serialize sensitive content or hashes
- ❄️ **No dependencies except Nix builtins**

## Why?

Nix already prints excellent diagnostics for evaluator errors. It is less helpful
when a framework knows that twenty independent declarations are invalid but can
only throw at the first one. Expected validation failures should be ordinary
data, not an improvised obstacle course of `tryEval` calls.

`nix-diagnostics` keeps producing and presenting diagnostics separate:

```text
producer -> normalized report -> renderer or checked-value guard
```

A producer can therefore accumulate everything it knows, tools can consume the
same report as JSON, and regular users still get a useful error directly from
Nix.

## Usage

### Add the flake

Add the standalone flake as an input:

```nix
{
  inputs.nix-diagnostics.url = "github:oddlama/nix-diagnostics";

  outputs = { nix-diagnostics, ... }:
    let
      diagnostics = nix-diagnostics.lib;
    in
    {
      # Use diagnostics here.
    };
}
```

The main flake has no inputs and no output that reaches outside the library, so
nothing a consumer evaluates — including `nix flake show` — can pull in nixpkgs.
Development tooling is isolated in `tests/flake.nix`, which is a separate flake
consumers never see. During development, consumers can substitute a local
checkout without changing or relocking their declared input:

```sh
nix eval \
  --override-input nix-diagnostics path:../nix-diagnostics \
  .#your-output
```

### Without flakes

From a checkout, import the library directly; it has no dependencies:

```nix
let d = import ./nix-diagnostics/src;
in d.report.fromList [ (d.error { code = "example"; message = "failed"; }) ]
```

### Run the showcase

For a quick tour of colored multi-source labels, overlapping and nested
multiline spans, causes, warnings, advice, help, notes, and suggestions:

```sh
nix eval --raw github:oddlama/nix-diagnostics#showcase
```

The showcase is a rendered string rather than a runnable app, so reading it pulls
in nothing at all. It deliberately emits ANSI color and assumes a 120-column
terminal.
Library renderers never guess terminal capabilities; normal machine-facing and
checked-value output remains colorless unless color is explicitly requested.

### Create a diagnostic

First register the source you want to cite, then attach one or more labels to a
diagnostic:

```nix
let
  d = nix-diagnostics.lib;

  source = d.source.inline {
    name = "services.nix";
    language = "nix";
    content = ''
      services.blog = {
        executor = "auto";
      };
    '';
  };

  problem = d.diagnostic.withHelp "select a provider explicitly" (
    d.diagnostic.withLabel
      (d.label.primary {
        inherit source;
        span = d.span.range {
          start = { line = 1; column = 1; };
          end = { line = 1; column = 14; };
        };
        message = "this service needs exactly one executor";
      })
      (d.error {
        code = "provider.ambiguous";
        message = "multiple providers match the blog executor";
      })
  );

  report = d.report.fromList [ problem ];
in
d.render.default report
```

The default renderer returns a string similar to:

```text
error[provider.ambiguous]: multiple providers match the blog executor
  ╭─▶ services.nix:1:1
  │
1 │ services.blog = {
  · ───────────── this service needs exactly one executor
2 │   executor = "auto";
  ╰────
  = help: select a provider explicitly
```

A diagnostic may cite several sources. Sources can be inline text, generated
text, files loaded lazily with explicit renderer authority, or location-only
descriptors for sensitive data. A declared SHA-256 content hash is verified before
an excerpt is shown; stale content degrades to its location instead of presenting
the wrong line.

### Add a structured suggestion

Suggestions remain structured data. The pure-Nix renderer shows applicability,
edit locations, and bounded replacement previews without applying anything:

```nix
suggestion = d.suggestion.make {
  message = "select this provider explicitly";
  applicability = "manual"; # machine | maybe | manual
  edits = [
    (d.suggestion.edit {
      source = source;
      span = d.span.range {
        start = { line = 2; column = 3; };
        end = { line = 2; column = 7; };
      };
      replacement = "local";
      expectedHash = source.hash;
    })
  ];
};

problem = d.diagnostic.withSuggestion suggestion problem;
```

Source descriptors become report-local source IDs and are registered even when
used only by an edit. Spans are normalized, invalid applicability values become
`manual`, and malformed edits are discarded. A `machine` suggestion with no edits
or any edit lacking `expectedHash` is downgraded to `maybe`. An editing tool must
still verify every hash and reject conflicting edits before applying them. Compact
rendering keeps only the suggestion summary; graphical and narrated rendering show
up to `maxSuggestionEditsPerSuggestion` edit previews.

### Guard a value

Use `guard` at the boundary where accumulated diagnostics should become visible
to ordinary consumers:

```nix
d.guard {
  inherit report;
  value = {
    result = expensiveResult;
  };
}
```

If the report contains errors, forcing the guarded value throws one rendered
report. Incomplete graph validation also rejects the value, without claiming a
configuration error. Only after successful graph validation and a complete
error-free severity check are warnings emitted with `builtins.warn` and the
original value returned without forcing unrelated fields. Advice is retained but not
emitted by default:

```nix
d.guard {
  inherit report value;
  emitAdvice = true;
}

# Trusted native reports may explicitly allow their declared file paths.
d.guard {
  inherit report value;
  renderOptions.sourceLoading = "declared-files";
}
```

Graph validation always runs at this closed boundary and cannot be disabled by a
report producer. A dangling cause, related
diagnostic, label/context/edit source, or causal cycle therefore becomes a
protocol diagnostic rather than silently disappearing.
Only diagnostics reachable from `report.roots` through cause or related edges are
active; unreachable registry entries neither block nor render. A graph too large
or too deep to traverse within the exported `report.graphLimits` reports
`diagnostics::graph-limit` as a warning. It does not turn unknown validity into a
known error, but `guard` rejects the value with `diagnostics::graph-incomplete`:
unknown validation is not permission to expose output. Diagnostic codes alone
never grant or withhold guard authority.

`guard` is not an exception catcher for its payload. If otherwise unstructured
code throws after a clean report, its native Nix error remains visible.
`builtins.tryEval` cannot recover that error's message or trace and does not catch
every evaluator failure, so automatically converting arbitrary throws into rich
reports is not possible in pure Nix. Use explicit diagnostics for expected
failures and `builtins.addErrorContext` when an uncaught native error only needs
additional operation context.

### Admit and combine reports

A decoded protocol value from another process or library should enter through
`d.report.fromValue`; JSON text should enter through `d.report.fromJSON`. Both
validate the format and protocol version, normalize every source, diagnostic,
label, and span, and replace malformed entries with explicit protocol diagnostics.
JSON input has a byte ceiling before decoding. `d.report.toJSON` serializes a
normalized report, while `isValue` performs a non-normalizing shape and version
check on a decoded value. Malformed JSON syntax still throws from
`builtins.fromJSON`: pure Nix cannot reliably catch that parser exception, so use
`fromJSON` only when syntax is already trusted and use `fromValue` at the protocol
admission boundary. Unknown protocol fields are discarded; producer-specific
information belongs under `data.<namespace>` and is retained when JSON-safe.

Native labels, suggestion edits, and structured contexts accept either a source
descriptor or an explicitly registered source ID. Descriptors are collected into
the report registry automatically. `d.context.make` normalizes optional `source`,
`span`, and `label` references while retaining bounded JSON-safe producer fields.
Renderers show a context frame's `message` and the location of its own
`source`/`span` or its `label`, and describe a frame carrying only a location by
that location. Remaining producer fields stay machine-readable and are not
rendered, so a frame with neither a message nor a location produces no output.

Reports are intentionally easy to compose:

```nix
report = d.report.combine [
  parserReport
  schemaReport
  providerReport
];
```

Report-local IDs are non-empty strings of at most 256 bytes. Compatible source
and diagnostic entries are deduplicated. Conflicting IDs inside one report are
rejected because their references are ambiguous. When combining separate reports, report scope makes that ambiguity resolvable: conflicting IDs
are renamed deterministically and known references are rewritten to match. If a
producer needs to inspect graph problems before guarding a value:

```nix
inspection = d.report.validate report;
# inspection.ok
# inspection.dangling
# inspection.cycleWitnesses
# inspection.issues
# inspection.unreachable  # null if reachability was truncated
# inspection.truncated
```

`hasErrors` and `hasWarnings` return `true` for a known active match, `false`
only after complete reachability proves absence, and `null` otherwise. Direct
root severities remain known even when the edge budget is exhausted.
`severityIds` returns `{ error, warning, advice, complete }`; its lists retain
known active IDs and are lower bounds when `complete = false`. Exact-list
queries (`errors`, `warnings`, `advice`, `reachableIds`, `rootIdsBySeverity`)
return `null` when their answer cannot be completed, never a misleading partial
list. A complete severity query does not replace closed graph validation: a
report with no errors can still have an uninspected causal cycle.

This deliberately changes the former fail-open behavior and the exhausted-query
return types. Callers must handle uncertainty rather than coerce it to success.

`d.report.withValidation report` returns the report with those protocol issues
added as ordinary root diagnostics. Foreign admission uses generous ceilings
before deep normalization to stop mechanically generated/pathological structures,
not ordinary large reports. Oversized registries, field collections, strings,
embedded sources, or suggestion edits become one `diagnostics::report-limit`
error. JSON-safe extension admission separately limits depth, total nodes,
collection width, and string bytes. Graph limits protect recursive traversal and
issue explosion; renderer limits separately protect terminals and logs. The
exported `report.admissionLimits`, `report.extensionLimits`, and
`report.graphLimits` make all three structural policies inspectable.

### Choose a renderer

```nix
d.render.default report    # Unicode source excerpts, no color or file reads
d.render.ansi report       # Explicit ANSI color, 120 columns by default
d.render.ascii report      # Stable ASCII source excerpts
d.render.narrated report   # Linear, screen-reader-friendly wording
d.render.compact report    # Short source-free summaries
d.render.files report      # Trusted declared paths, no color
d.render.ansiFiles report  # Trusted declared paths plus ANSI color
d.render.custom {
  mode = "graphical";             # graphical | narrated | compact
  charset = "unicode";            # unicode | ascii
  color = "ansi";                 # ansi | never
  width = 120;                    # deterministic, never autodetected
  snippets = true;                # false renders source-free summaries
  tabWidth = 4;
  contextLines = 2;
  rootIds = [ "diagnostic-0" ];   # render only these roots
  throwStyle = false;             # drop the severity prefix on the first root
  sourceLoading = "declared-files"; # explicit authority to read declared paths

  maxDiagnostics = 100;           # roots selected for rendering
  maxRenderedDiagnostics = 500;   # roots plus nested relations
  maxOutputBytes = 1048576;       # one budget across the complete rendering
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
} report
```

Every option is optional and is normalized against the selected profile.
Unrecognized values fall back to the profile's value rather than to whichever
setting happens to be more permissive: in particular any `sourceLoading` other
than the exact string `declared-files` means `embedded-only`.

Rendering options are normalized and clamped to hard safety ceilings. One global
byte budget is consumed across roots, nested relations, and their formatting, in
addition to the global diagnostic-count budget; rendered output never exceeds
`maxOutputBytes`, because the trailing omission line is reserved from the budget
and no truncation marker is emitted that the remainder cannot cover.
Collection and source-window truncation is explicit. Labels from the same source
share overlapping or adjacent windows, with heavy primary and light secondary
rails for same-line, nested, and multiline spans. Long multiline spans retain
both endpoints and explicitly omit their interior when necessary. Rail batches
are bounded, and layouts whose horizontal clipping would make merged markers
ambiguous conservatively fall back to separate snippets. Start and exclusive-end
coordinates are both checked against available source contents; a partially
out-of-bounds span degrades to its location rather than drawing a misleading
underline. Single-line fields and excerpts neutralize terminal and
directional control characters. Byte limits never split UTF-8: oversized ASCII is
clipped, while a non-ASCII field or source line which cannot be clipped safely is
replaced with an explicit bounded omission. Rendering is deterministic and never
autodetects terminal width or color support. ANSI styling is an explicit option;
the default profile remains stable and colorless. The default profile renders
embedded content only, so foreign reports cannot grant themselves
filesystem read authority. Each selected source is loaded and split into lines at
most once per rendering invocation. Trusted callers may use the `files` profiles
or opt into `declared-files` through `render.custom`, `render.forThrowWith`,
`render.forWarningWith`, or `guard.renderOptions`. Optional presentation tooling can always be added later
without changing the report protocol.

## Main API

The current public surface is grouped into a few small namespaces:

- `error`, `warning`, and `advice`
- `diagnostic.*` immutable combinators, which return normalized values and treat
  an unavailable (`null`) optional label as a no-op
- `source.file`, `source.inline`, `source.generated`, and `source.locationOnly`
- `span.point`, `span.range`, `span.bytes`, and `span.locationFromAttr`
- `label.primary`, `label.secondary`, and `label.atAttr`
- `context.make`
- `suggestion.make` and `suggestion.edit`
- `report.make`, `report.fromList`, `report.fromValue`, `report.fromJSON`,
  `report.toJSON`, `report.isValue`, `report.combine`, and graph validation helpers;
  `report.admissionLimits`, `report.extensionLimits`, `report.jsonLimits`, and
  `report.graphLimits` expose the structural safety envelopes
- `report.errors`, `report.warnings`, `report.advice`, and `report.severityIds`
  for severity queries; `report.reachableIds`, `report.diagnosticIds`, and
  `report.withRoots` for graph selection
- `render.default`, `render.ansi`, `render.ascii`, `render.narrated`,
  `render.compact`, `render.files`, `render.ansiFiles`, and `render.custom`, plus
  configurable `render.forThrowWith` and `render.forWarningWith`
- `guard`, with optional `renderOptions`

Names ending in `Of` (`report.severityIdsOf`, `report.rootIdsBySeverityOf`,
`report.validateOf`, `report.withValidationOf`, `guardOf`) take an
already-normalized report and skip re-admitting it (`guardOf` takes the same
specification as `guard`, with an already-normalized `report`). These are for
trusted native producers using the constructors, not decoded foreign data;
`guardOf` still unconditionally checks graph validation and severity, and its
normal rendering path retains that native admission boundary rather than
silently replacing the report with a foreign-admission limit error. Prefer the
plain names, which accept any report value. Everything else reachable from
these namespaces — wire helpers, renderer profiles, the emergency renderer — is
an implementation detail rather than a supported surface.

Normalized reports use the format name `nix-diagnostics`, currently at protocol
version `1`. Public constructors contain malformed outer values and return
normalized fallback records; reports and extension data are JSON-safe by
construction. This native repair is intentionally lossy and does not add a
companion protocol diagnostic for every replaced or discarded field. Decoded
foreign reports should use `report.fromValue`, whose admission boundary can report
malformed entries explicitly. More formal API documentation is intentionally
postponed until the project has settled on a shared documentation approach with
Quiver.

## Credits

The diagnostic model and rendering UX are strongly inspired by
[`miette`](https://github.com/zkat/miette), an excellent Rust diagnostics
library (check it out!).

`nix-diagnostics` is an independent pure-Nix implementation and does not depend
on miette at runtime. Many thanks to its authors and contributors for building a
very good thing to learn from.

## License

Licensed under the [Apache License 2.0](./LICENSE).

## Development

The expression suite checks normalized data and deterministic rendering in one
evaluator process. The process suite separately verifies real exit codes, stderr,
`throw`, `builtins.warn`, source excerpts, source-read authority, and
sensitive-source redaction. Each process case has a 30-second timeout when GNU
`timeout` is available (`NIX_DIAGNOSTICS_TEST_TIMEOUT` overrides it):

```sh
./tests/run.sh            # expression suite, on the ambient evaluator
./tests/process/run.sh    # process suite
```

Both runners are deliberately flake-free: they need no inputs, always see the
working tree rather than the last commit, and run on every supported upstream
Nix release. Lix runs the process suite natively; the pipe-syntax expression
suite uses upstream Nix as described below. For the machine-readable per-case report:

```sh
nix eval --impure --json --expr 'import ./tests { diagnostics = import ./src; }'
```

Development tooling that needs nixpkgs lives in the `tests/` support flake, which
pins its own nixpkgs and locates the repository through `NIX_DIAGNOSTICS_ROOT`
(defaulting to the working directory):

```sh
nix run 'path:./tests#test'           # expression suite under pinned upstream Nix
nix run 'path:./tests#process-tests'  # process suite under pinned upstream Nix
nix run 'path:./tests#format-check'   # nixfmt over every tracked Nix file
nix run 'path:./tests#benchmark'      # comparative evaluator profiling
```

The `#test` app exists for evaluators without pipe-operator support, currently
Lix: the suite uses pipe syntax, so Lix runs everything else natively and
delegates only this to the pinned upstream Nix.

Comparative evaluator profiling lives in [`benchmarks/`](./benchmarks/README.md).
The standard-library runner uses isolated evaluator processes, warmups, repeated
samples, `--no-eval-cache`, GNU `time`, and records wall/RSS distributions without
creating a CI timing threshold.

GitHub Actions runs both suites directly on each supported Nix release, so they
exercise that release rather than a pinned evaluator, and checks formatting once.
