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
- `tests/cases.nix` is the pipe-syntax expression suite.
- `tests/process/` verifies real evaluator stderr, warnings, throws, exit status,
  and source authority without pipe syntax.
- `tests/flake.nix` is dependency-isolated support infrastructure. It is selected
  as `path:.?dir=tests`, pins nixpkgs, and supplies test/showcase/benchmark apps.
- `examples/showcase.nix` is the diverse report rendered by `nix run .#showcase`.
- `benchmarks/` contains comparative isolated-process evaluator profiling.
- `.github/workflows/ci.yml` pins actions and tests Nix 2.24.14, Nix 2.31.3, and
  current stable Lix.

## Dependency boundaries

- The main `flake.nix` has no inputs and the runtime library imports only Nix
  builtins.
- nixpkgs, Python, GNU time, and packaged upstream Nix belong only to the
  `tests/flake.nix` support boundary.
- The main showcase app lazily forwards the support-flake app with
  `builtins.getFlake`; merely consuming `.lib` does not evaluate or lock nixpkgs.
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
  require explicit trusted authority.
- Keep admission, graph, renderer-output, and source-authority limits conceptually
  separate. Truncation and omissions must be explicit.
- Preserve the exact last-resort string:
  `[diagnostics::render-failed] diagnostic rendering failed`.

## Verification

From the repository root:

```sh
nix --accept-flake-config eval --json 'path:.?dir=tests#testReport'
nix --accept-flake-config eval --raw 'path:.?dir=tests#test'
nix --accept-flake-config run 'path:.?dir=tests#test' # upstream-Nix runner
./tests/process/run.sh
nix --accept-flake-config run path:.#showcase
nix --accept-flake-config flake check 'path:.?dir=tests'
```

Also run Statix and Deadnix over changed Nix modules when available. Profiling is
comparative, uses repeated isolated processes, and must not become a brittle CI
timing threshold.

## Change discipline

- Prefer focused modules with explicit dependencies over recursive scopes.
- Use precise edits, deterministic ordering, bounded traversal, and focused tests
  for every malformed-input or rendering edge case.
- Keep public constructors normalized and JSON-safe.
- Update `DESIGN.md` and `README.md` when behavior or public API changes.
- Use focused conventional commits. Do not rewrite or squash unrelated history.
