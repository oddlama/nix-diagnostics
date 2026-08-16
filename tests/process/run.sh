#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

export NIX_DIAGNOSTICS_ROOT="$root"

nix_eval() {
  local case_name="$1"
  local runner=(nix)
  if command -v timeout >/dev/null 2>&1; then
    runner=(timeout --signal=TERM --kill-after=5 "${NIX_DIAGNOSTICS_TEST_TIMEOUT:-30}" nix)
  fi
  "${runner[@]}" --extra-experimental-features "nix-command pipe-operators" \
    eval --impure --show-trace \
    --expr "
      let
        root = builtins.toPath (builtins.getEnv \"NIX_DIAGNOSTICS_ROOT\");
        diagnostics = import (root + \"/src\");
        testCase = import (root + \"/tests/process/${case_name}.nix\");
      in
      testCase { inherit diagnostics; }
    "
}

expect_in() {
  local needle="$1"
  local file="$2"
  if ! grep -Fq -- "$needle" "$file"; then
    echo "expected '$needle' in $file" >&2
    sed 's/^/| /' "$file" >&2
    exit 1
  fi
}

if nix_eval error >"$tmp/error.stdout" 2>"$tmp/error.stderr"; then
  echo "error case unexpectedly succeeded" >&2
  exit 1
fi
expect_in "error: [process.error] process-level error" "$tmp/error.stderr"
expect_in "process-test.nix:1:1" "$tmp/error.stderr"
expect_in "declared here" "$tmp/error.stderr"
expect_in "help: fix the process test" "$tmp/error.stderr"
expect_in "error[process.second-error]: independent second error" "$tmp/error.stderr"

nix_eval warning >"$tmp/warning.stdout" 2>"$tmp/warning.stderr"
expect_in "42" "$tmp/warning.stdout"
expect_in "evaluation warning: [process.warning] process-level warning" "$tmp/warning.stderr"

if nix_eval sensitive >"$tmp/sensitive.stdout" 2>"$tmp/sensitive.stderr"; then
  echo "sensitive error case unexpectedly succeeded" >&2
  exit 1
fi
expect_in "[process.sensitive] sensitive value is invalid" "$tmp/sensitive.stderr"
expect_in "secret.nix:1:12" "$tmp/sensitive.stderr"
if grep -Fq -- "TOPSECRET" "$tmp/sensitive.stderr"; then
  echo "sensitive source content leaked into stderr" >&2
  sed 's/^/| /' "$tmp/sensitive.stderr" >&2
  exit 1
fi

if nix_eval foreign-source >"$tmp/foreign-source.stdout" 2>"$tmp/foreign-source.stderr"; then
  echo "foreign source error case unexpectedly succeeded" >&2
  exit 1
fi
expect_in "[process.foreign-source] foreign source must not grant read authority" "$tmp/foreign-source.stderr"
expect_in "file source loading disabled; location only" "$tmp/foreign-source.stderr"
if grep -Fq -- "broken = 123;" "$tmp/foreign-source.stderr"; then
  echo "foreign source path was read without explicit authority" >&2
  sed 's/^/| /' "$tmp/foreign-source.stderr" >&2
  exit 1
fi

printf 'ok\n'
