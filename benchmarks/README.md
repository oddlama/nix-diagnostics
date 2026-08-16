# Evaluator profiling

This directory contains a comparative profiling harness, not a product/runtime
dependency or a CI timing gate. It runs every sample in a fresh evaluator process
with the evaluation cache disabled and records wall time plus peak RSS.

Requirements:

- Nix or Lix
- Python 3 standard library
- GNU `time` available on `PATH`

Run the full default matrix with one warmup and five measured samples directly,
or through the dependency-isolated test-support flake:

```sh
./benchmarks/run.py --output benchmark-results.json
nix run 'path:.?dir=tests#benchmark' -- --output benchmark-results.json
```

Run a quick focused comparison:

```sh
./benchmarks/run.py \
  --workloads wide,shared \
  --phases admit,validate,graphical \
  --scales 100 \
  --warmups 1 \
  --samples 5 \
  --output benchmarks/results/nix-2.31.json
```

Use a specific evaluator or GNU time binary with `--nix`/`--time-bin`, or the
`NIX`/`TIME_BIN` environment variables:

```sh
NIX=/path/to/lix ./benchmarks/run.py --output benchmarks/results/lix.json
```

## Workloads

- `wide`: many independent root diagnostics
- `deep`: one long causal chain
- `shared`: many causal branches sharing one leaf
- `source-heavy`: independent diagnostics with distinct embedded source bodies

The default scales are intentionally below hard protocol limits. Override them
with `--scales`; source body size is configurable with `--source-bytes`.

## Phases

- `construct`: native constructor and report normalization
- `admit`: canonical decoded-value admission through `report.fromValue`
- `validate`: bounded graph inspection
- `compact`: compact rendering
- `graphical`: default source-aware rendering
- `throw-render`: error-root selection and throw-profile rendering, without throwing
- `guard`: complete process-level validation/render/throw path; exit status 1 is
  expected and stderr is discarded so terminal I/O does not dominate the sample

The JSON result records every sample, evaluator version, command, UTC timestamp,
machine details, warmup/sample counts, and summary distributions. Compare
medians and distributions across evaluator versions and workloads. Do not turn
these measurements into brittle shared-runner CI thresholds.

For Nix 2.31 evaluator flamegraphs, run one selected expression directly with
Nix's `eval-profiler`, `eval-profile-file`, and `eval-profiler-frequency` settings.
Keep flamegraph collection separate from repeated wall/RSS measurements because
instrumentation changes evaluator cost.
