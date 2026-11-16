[Installation](#-installation) \| [Usage](#-usage) \| [API overview](#-api-overview)

# 🩺 nix-diagnostics

`nix-diagnostics` brings structured errors and warnings to pure Nix. Instead of
throwing at the first problem, your library collects diagnostics with source
labels, causes and suggestions into a report. Users get one readable error
straight from Nix, and tools can read the same report as JSON.

- 🧱 **Structured and versioned reports** instead of preformatted error strings
- 📍 **Multiple labeled sources per diagnostic**, using line and column positions or byte spans
- 🌳 **Causes and related diagnostics** that form a validated graph
- 🖨️ **Unicode, ASCII, ANSI-color, narrated and compact rendering**, all in pure Nix
- 🧺 **Accumulated errors and warnings** behind a lazy guard that reports them all at once
- 🔒 **Location-only sources** for sensitive files, without content or hashes in the report
- ❄️ **No dependencies** besides Nix builtins

<img src="https://github.com/user-attachments/assets/3d002d70-0b5e-4032-bd5e-f402d8c41134" alt="Rendered showcase with an ambiguous provider error and a deprecation warning" width="100%" />

The screenshot above is part of the showcase. To see all of it in your own
terminal (at least 120 columns wide), run:

```sh
nix eval --raw github:oddlama/nix-diagnostics#showcase
```

## Why?

Nix prints great errors when evaluation itself fails, but `throw "something
went wrong"` can only carry a project so far. A library often knows about many
problems at once, and `throw` only lets it report the first one as a plain
string. Catching errors with `tryEval` doesn't help either, since it can't tell
you what went wrong.

So I wanted expected errors to be plain data. A library collects everything it
knows into a report and only decides at the very end whether evaluation may
continue. Nix renders the result itself, so no wrapper CLI is needed.

## 📦 Installation

Add nix-diagnostics as a flake input. It has no inputs of its own, so it won't
add anything else to your lock file.

```nix
{
  inputs.nix-diagnostics.url = "github:oddlama/nix-diagnostics";

  outputs = { nix-diagnostics, ... }:
    let
      d = nix-diagnostics.lib;
    in
    {
      # Use d here
    };
}
```

Without flakes, import `src` from a checkout:

```nix
let
  d = import ./nix-diagnostics/src;
in
d.render.default (d.report.fromList [
  (d.error { code = "example"; message = "something went wrong"; })
])
```

You need Nix 2.24 or newer, and Lix works too. CI tests Nix 2.24.14, Nix 2.31.3
and the current stable Lix. The library itself doesn't use any experimental Nix
features.

## 🔧 Usage

All examples below assume `d = nix-diagnostics.lib`.

### Creating diagnostics

`d.error`, `d.warning` and `d.advice` create a diagnostic. Each one needs a code
and a message, and can have labels, help, notes and more. A label points at a
span in a source:

```nix
let
  source = d.source.inline {
    name = "services.nix";
    language = "nix";
    content = ''
      services.blog = {
        executor = "auto";
      };
    '';
  };

  problem = d.error {
    code = "provider::ambiguous";
    message = "multiple executors match service `blog`";
    labels = [
      (d.label.primary {
        inherit source;
        span = d.span.range {
          start = { line = 2; column = 14; };
          end = { line = 2; column = 20; };
        };
        message = "automatic selection is ambiguous";
      })
    ];
    help = [ "select one executor explicitly" ];
  };
in
d.render.default (d.report.fromList [ problem ])
```

This renders as:

```text
error[provider::ambiguous]: multiple executors match service `blog`
  ╭─▶ services.nix:2:14
  │
1 │ services.blog = {
2 │   executor = "auto";
  ·              ────── automatic selection is ambiguous
3 │ };
  ╰────
  = help: select one executor explicitly
```

Spans use one-based lines and columns just like Nix, and `end` is exclusive.
Use `d.span.point` if you only know a single position, or `d.span.bytes` for
zero-based UTF-8 byte offsets from a parser. To extend an existing diagnostic,
use the `d.diagnostic.with*` functions, for example
`d.diagnostic.withNote "some note" problem`.

Besides `d.source.inline`, there is `d.source.generated` for generated text,
`d.source.file` for files and `d.source.locationOnly` for sensitive data.
Renderers only read files if you allow it (see [Rendering](#rendering)), and
location-only sources never put their content or a hash into the report. Inline
sources carry a SHA-256 hash of their content. If a source has a hash, the
renderer checks it before showing an excerpt, and only shows the location if
the content has changed.

Causes and related diagnostics refer to other diagnostics by ID. Give those
diagnostics an `id` and build the report with `d.report.make`:

```nix
d.report.make {
  diagnostics = [
    (d.error {
      id = "port-conflict";
      code = "network::port-conflict";
      message = "two services claim TCP port 8080";
    })
    (d.error {
      id = "deployment-blocked";
      code = "deployment::blocked";
      message = "deployment generation is blocked";
      causes = [ "port-conflict" ];
    })
  ];
  roots = [ "deployment-blocked" ];
}
```

```text
error[deployment::blocked]: deployment generation is blocked
caused by:
  error[network::port-conflict]: two services claim TCP port 8080
```

Only diagnostics reachable from `roots` are rendered or counted. Without
`roots`, every diagnostic is a root. Several diagnostics can share one cause,
but causes must not form a cycle.

### Guarding a value

Usually you only want to hand out a value if there are no errors. That's what
`d.guard` is for. Here's a typical config check that points at the offending
attribute:

```nix
let
  blog = config.services.blog;

  portError = d.diagnostic.withLabel
    (d.label.atAttr {
      attrs = blog;
      attr = "port";
      message = "must be between 1 and 65535";
    })
    (d.error {
      code = "service::port";
      message = "services.blog has an invalid port";
    });

  report = d.report.fromList (if blog.port > 65535 then [ portError ] else [ ]);
in
d.guard {
  inherit report;
  value = config;
  # Labels from atAttr point at files, so allow reading them
  renderOptions.sourceLoading = "declared-files";
}
```

With a port of 80800, forcing the guarded value fails with:

```text
error: [service::port] services.blog has an invalid port
  ╭─▶ /path/to/config.nix:3:5
  │
2 │   services.blog = {
3 │     port = 80800;
  ·     ─ must be between 1 and 65535
4 │   };
  ╰────
```

`d.label.atAttr` uses `builtins.unsafeGetAttrPos`, which only knows where an
attribute starts, so its labels are single points. If Nix doesn't know the
position at all, it returns `null`. `d.diagnostic.withLabel` simply ignores a
`null` label, which is why it's used here instead of the `labels` list.

If the report contains errors, forcing the value throws all of them as one
error. Otherwise any warnings are printed with `builtins.warn` and you get the
original value back. Checking the report doesn't force anything inside the
value. Advice is only printed if you set `emitAdvice = true`.

The guard always validates the report first. Broken references and cycles
between causes become errors themselves. If a report is too large to validate
completely, the guard refuses the value with `diagnostics::graph-incomplete`,
because unknown isn't the same as fine.

`guard` doesn't catch errors thrown by the value itself. For those, you still
get Nix's normal error. Pure Nix can't turn arbitrary exceptions into
diagnostics, since `tryEval` hides the message. So use diagnostics for expected
errors, and `builtins.addErrorContext` if a native error just needs more
context.

### Suggestions

A diagnostic can suggest edits. Suggestions are just data, so renderers show a
preview but never apply anything:

```nix
d.diagnostic.withSuggestion (d.suggestion.make {
  message = "use the local executor";
  applicability = "machine"; # machine | maybe | manual
  edits = [
    (d.suggestion.edit {
      inherit source;
      span = d.span.range {
        start = { line = 2; column = 14; };
        end = { line = 2; column = 20; };
      };
      replacement = ''"local"'';
      expectedHash = source.hash;
    })
  ];
}) problem
```

This adds the following to the rendered error from above:

```text
  = suggestion (machine-applicable): use the local executor
      services.nix:2:14: replace with "\"local\""
```

`machine` tells tools that the edit is safe to apply automatically. It's
downgraded to `maybe` if there are no edits or if any edit lacks an
`expectedHash`, and invalid values become `manual`. A tool that applies edits
must check every hash against the current content and reject conflicting edits
first.

### Rendering

```nix
d.render.default report    # Unicode, no color
d.render.ansi report       # Unicode with ANSI colors
d.render.ascii report      # ASCII only
d.render.narrated report   # Linear text, screen-reader friendly
d.render.compact report    # Short summaries without source excerpts
d.render.files report      # Like default, but may read declared files
d.render.ansiFiles report  # Like ansi, but may read declared files
```

By default, renderers only show content that is embedded in the report. Reading
files needs your explicit permission, either through the `files` profiles or
with `sourceLoading = "declared-files"`. A report can never grant itself that
permission. Renderers also never guess the terminal width or color support, so
the output is always deterministic. Colors are off by default, because Nix may
mangle ANSI escapes in thrown errors.

All rendering is bounded: the number of diagnostics, source lines, output bytes
and so on. If something is cut off, the output says so.

`d.render.custom` lets you change any option. Invalid values fall back to the
profile default, and numbers are clamped to safe ranges. For `sourceLoading`,
anything but the exact string `"declared-files"` means no file access.
`d.guard` accepts the same options in `renderOptions`. If you want to `throw`
or warn yourself, `d.render.forThrowWith` and `d.render.forWarningWith` render
a report just like `guard` does.

<details>
<summary>All options of <code>render.custom</code> and their defaults</summary>

```nix
d.render.custom {
  mode = "graphical";              # graphical | narrated | compact
  charset = "unicode";             # unicode | ascii
  color = "never";                 # never | ansi
  width = 120;                     # never autodetected
  snippets = true;                 # false renders summaries without source excerpts
  sourceLoading = "embedded-only"; # embedded-only | declared-files
  contextLines = 1;
  tabWidth = 4;
  rootIds = null;                  # only render these roots (null renders all)
  throwStyle = false;              # drop the severity prefix of the first root

  maxDiagnostics = 100;            # roots selected for rendering
  maxRenderedDiagnostics = 500;    # roots plus nested causes and related diagnostics
  maxOutputBytes = 1048576;        # budget for the complete output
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

</details>

### Working with reports

A report is a plain, JSON-safe attrset with the format name `nix-diagnostics`
and protocol version `1`. You can merge reports from different places with
`d.report.combine`:

```nix
report = d.report.combine [ parserReport schemaReport providerReport ];
```

Entries with the same ID and the same content are kept once. Conflicting IDs
are renamed and all references to them are rewritten, so independent libraries
can't step on each other's IDs. Within a single report, two different entries
with the same ID are an error.

To pass a report to another tool, use `d.report.toJSON`. Reports from elsewhere
should come in through `d.report.fromValue`, which checks the format and
version and turns malformed entries into explicit diagnostics.
`d.report.fromJSON` does the same for JSON text, but Nix can't catch JSON syntax
errors, so only use it if you trust the input to be valid JSON. Unknown fields
are dropped. Put your own data under `data.<namespace>`, which is kept as long
as it's JSON-safe.

The native constructors like `d.error` don't fail on malformed input. Instead,
they quietly replace it with normalized fallbacks. That's why foreign data
should always go through `fromValue`, which reports what it had to fix.

To inspect a report before guarding a value:

```nix
d.report.hasErrors report  # true, false or null if unknown
d.report.errors report     # list of error IDs or null if unknown
d.report.validate report   # { ok, dangling, cycleWitnesses, issues, unreachable, truncated }
```

All traversals are bounded, so for very large reports some answers are `null`
instead of a guess. Please handle `null` explicitly and don't treat it as "no
errors". `d.report.withValidation` adds any validation problems to the report
as regular diagnostics.

## 📚 API overview

| Functions | Purpose |
|---|---|
| `error`, `warning`, `advice` | Create a diagnostic |
| `diagnostic.withLabel`, `withHelp`, `withNote`, `withUrl`, `withTag`, `withContext`, `withData`, `withSuggestion`, `withCauseId`, `withRelatedId` | Return a diagnostic with something added. A `null` label is ignored. |
| `source.inline`, `generated`, `file`, `locationOnly` | Describe a source |
| `span.point`, `range`, `bytes`, `locationFromAttr` | Describe a location in a source |
| `label.primary`, `secondary`, `atAttr` | Point at a span with a message |
| `context.make` | Describe the operation that was running, optionally with a location |
| `suggestion.make`, `edit` | Suggest edits |
| `report.make`, `fromList`, `combine`, `withRoots` | Build a report |
| `report.toJSON`, `fromValue`, `fromJSON`, `isValue` | Exchange reports with other tools |
| `report.hasErrors`, `hasWarnings`, `errors`, `warnings`, `advice`, `severityIds`, `rootIdsBySeverity`, `reachableIds`, `diagnosticIds` | Query a report |
| `report.validate`, `withValidation` | Check the diagnostic graph |
| `report.admissionLimits`, `extensionLimits`, `jsonLimits`, `graphLimits` | Inspect the safety limits |
| `render.default`, `ansi`, `ascii`, `narrated`, `compact`, `files`, `ansiFiles`, `custom` | Render a report |
| `render.forThrowWith`, `forWarningWith` | Render a report like `guard` does |
| `guard` | Throw all errors, or print warnings and return the value |

Functions ending in `Of` (`guardOf`, `report.validateOf`,
`report.withValidationOf`, `report.severityIdsOf`,
`report.rootIdsBySeverityOf`) take an already normalized report and skip
normalizing it again. They are meant for native producers, not foreign data,
and still run all the checks. Anything not listed here is internal and may
change at any time. [`DESIGN.md`](./DESIGN.md) describes the protocol and all
of its semantics in detail.

## ❤️ Contributing

Contributions and bug reports are welcome! Please read
[`DESIGN.md`](./DESIGN.md) and [`AGENTS.md`](./AGENTS.md) before changing
behavior or public interfaces.

```sh
# Expression suite, on whichever Nix you are running
./tests/run.sh
# Process suite: real exit codes, stderr, throw and builtins.warn.
# With GNU timeout, each case is limited to 30s (NIX_DIAGNOSTICS_TEST_TIMEOUT overrides it).
./tests/process/run.sh
# Machine-readable results of the expression suite
nix eval --impure --json --expr 'import ./tests { diagnostics = import ./src; }'

# Tooling from the separate tests/ flake, which pins its own nixpkgs
nix run 'path:./tests#test'           # Expression suite with pinned upstream Nix
nix run 'path:./tests#process-tests'  # Process suite with pinned upstream Nix
nix run 'path:./tests#format-check'   # nixfmt over all tracked Nix files
nix run 'path:./tests#benchmark'      # Comparative evaluator profiling
```

Both test runners work without flakes, so they always test your working tree
with the Nix you run them with. The expression suite uses pipe operators, which
Lix doesn't have, so on Lix use `nix run 'path:./tests#test'` for it instead.
CI runs both suites on every supported Nix release and checks formatting once.
Profiling is explained in [`benchmarks/README.md`](./benchmarks/README.md).

## 🙏 Credits

The diagnostic model and the rendering are heavily inspired by
[miette](https://github.com/zkat/miette), an excellent Rust diagnostics library
(check it out!). nix-diagnostics is an independent pure-Nix implementation and
doesn't depend on miette. Many thanks to its authors and contributors for
building such a great thing to learn from.

## 🤖 LLM-ware

As you may have noticed, nix-diagnostics is LLM-ware. I designed it, but the
implementation was largely written by an LLM. I have manually reviewed the code
and tested it, but at the end of the day most of it is not written by a human.

## 📜 License

Licensed under the Apache License, Version 2.0 ([LICENSE](./LICENSE) or
<https://www.apache.org/licenses/LICENSE-2.0>).
