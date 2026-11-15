# Working on nix-diagnostics

This repository is an independent, builtins-only Nix library. Read
[`DESIGN.md`](./DESIGN.md) for protocol semantics and [`README.md`](./README.md)
for user-facing behavior before changing public data shapes or rendering policy.

## Structural map

- `src/default.nix` explicitly assembles the public library.
- `src/{diagnostic,label,source,span,suggestion,context}.nix` implement public
  constructors and normalization.
- `src/report.nix` owns report construction, combination, admission, graph-facing
  helpers, and serialization entry points.
- `src/report/` contains foreign admission, graph validation, identity rewriting,
  and decoded protocol-value handling.
- `src/render/` contains independent renderer profiles, options, source loading,
  layouts, ANSI styling, suggestion previews, and report traversal.
- `src/internal.nix` and `src/internal/` contain sealed implementation helpers;
  they are not a public extension surface.
- `tests/cases.nix` is the pipe-syntax expression suite; `tests/graph-limits.nix`
  covers bounded severity, validation, and guard authorization.
- `tests/process/` verifies real evaluator stderr, warnings, throws, exit status,
  and source authority without pipe syntax.
- `tests/run.sh` and `tests/process/run.sh` are the flake-free suite runners and
  see the working tree. The expression suite requires upstream Nix's pipe syntax;
  the process suite runs on every supported evaluator, including Lix.
- `tests/flake.nix` is dependency-isolated tooling, selected as `path:./tests`. It
  pins nixpkgs and locates the repository through `NIX_DIAGNOSTICS_ROOT`, never
  through `../`, so it stays addressable without a `dir` flake parameter.
- `examples/showcase.nix` is the diverse report behind the `showcase` flake
  output, read with `nix eval --raw <flake>#showcase`.
- `benchmarks/` contains comparative isolated-process evaluator profiling.
- `.github/workflows/ci.yml` pins actions and tests Nix 2.24.14, Nix 2.31.3, and
  current stable Lix.

## Dependency boundaries

- The main `flake.nix` has no inputs and the runtime library imports only Nix
  builtins.
- nixpkgs, Python, GNU time, and packaged upstream Nix belong only to the
  `tests/flake.nix` support boundary.
- The main flake exposes only `lib` and the rendered `showcase` string, so no
  output it has can reach the support flake or lock nixpkgs.
- No flake reference may use `?dir=`: Nix before 2.25 rejects it on `path:` refs
  and Lix rejects it on `git:` refs, so there is no spelling that works on every
  supported evaluator.
- Do not introduce nixpkgs `lib`, overlays, `callPackage`, or external runtime
  commands into `src/`.
- Pipe operators are intentionally confined to `tests/cases.nix`. Library and
  process-test expressions must remain parseable by Lix.

## Protocol and safety invariants

- Canonical reports are JSON-safe `{ format, version, sources, diagnostics,
  roots }` values.
- `report.fromValue` is the bounded semantic admission boundary for decoded
  foreign values. `report.fromJSON` is only a convenience for syntactically
  trusted JSON because Nix cannot reliably catch JSON parser failures.
- Causes must be acyclic; related-only cycles are valid. Only root-reachable
  diagnostics affect rendering, severity, and guards.
- Expected failures are explicit accumulated diagnostics, not exception-driven
  control flow. `builtins.tryEval` cannot recover exception text or traces and is
  not a universal evaluator exception boundary.
- Rendering defaults to `sourceLoading = "embedded-only"`. Declared file reads
  require explicit trusted authority. Option normalization must fail closed:
  only an exact opt-in value grants an authority, never "anything but the safe
  value".
- Resolve sources through `data.resolve` so snippet policy is checked wherever
  content is loaded. A declared path's shape must be validated before probing it;
  `builtins.pathExists` raises errors `tryEval` cannot catch. Its file type must
  be checked before reading it; `builtins.readFile` raises one on a directory.
- Keep admission, graph, renderer-output, and source-authority limits conceptually
  separate. Truncation and omissions must be explicit. Renderer budgets are
  exact: reserve space for omission markers rather than appending past a limit.
  Graph traversal budgets mean validation is incomplete, not invalid: the
  finding stays a warning, but guards must reject unknown validation. Bounded
  prefixes never prove absence of errors or unreachability.
- Charset-dependent characters belong in `text.characters`, never inline; the
  ASCII profiles are asserted to be printable ASCII in full.
- Public functions normalize whatever they are given. The `*Of` variants take an
  already-normalized report and exist so `guard` and the renderers normalize
  once; never call them with unnormalized input.
- Preserve the exact last-resort string:
  `[diagnostics::render-failed] diagnostic rendering failed`.

## Verification

From the repository root:

```sh
./tests/run.sh                        # expression suite
./tests/process/run.sh                # process suite
nix run 'path:./tests#test'           # expression suite under pinned upstream Nix
nix run 'path:./tests#format-check'
nix eval --raw 'path:.#showcase'
nix eval --impure --json --expr 'import ./tests { diagnostics = import ./src; }'
```

Changes to flake plumbing or process assertions must be checked against Nix
2.24, Nix 2.31, and current Lix, which disagree about flake reference syntax and
about the prefix `builtins.warn` output carries.

Also run Nixfmt, Statix, and Deadnix over changed Nix modules when available; the
tree is expected to stay clean under all three. Profiling is comparative, uses
repeated isolated processes, and must not become a brittle CI timing threshold.

## Change discipline

- Prefer focused modules with explicit dependencies over recursive scopes.
- Use precise edits, deterministic ordering, bounded traversal, and focused tests
  for every malformed-input or rendering edge case.
- Keep public constructors normalized and JSON-safe.
- Update `DESIGN.md` and `README.md` when behavior or public API changes.
- Use focused conventional commits. Do not rewrite or squash unrelated history.
