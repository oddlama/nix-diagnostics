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
        root = /. + (builtins.getEnv \"NIX_DIAGNOSTICS_ROOT\");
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

# `builtins.warn` output is prefixed by the evaluator, not by the library: Nix
# writes `evaluation warning:` and Lix writes `warning:`. Assert only that the
# rendered text reached a warning line.
expect_warning() {
  local needle="$1"
  local file="$2"
  if ! grep -Fq -- "warning: $needle" "$file"; then
    echo "expected a warning line containing '$needle' in $file" >&2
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
expect_warning "[process.warning] process-level warning" "$tmp/warning.stderr"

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

for case_name in graph-incomplete guard-known-error; do
  if nix_eval "$case_name" >"$tmp/$case_name.stdout" 2>"$tmp/$case_name.stderr"; then
    echo "$case_name unexpectedly authorized a value" >&2
    exit 1
  fi
  expect_in "[diagnostics::graph-incomplete] cannot authorize a value" "$tmp/$case_name.stderr"
  if grep -Fq 'GUARD_FORCED_PAYLOAD' "$tmp/$case_name.stderr"; then
    echo "$case_name forced the guarded payload" >&2
    exit 1
  fi
done
expect_in "[process.must-block] known error after wide warnings" "$tmp/guard-known-error.stderr"

nix_eval guard-native-admission >"$tmp/guard-native-admission.stdout" 2>"$tmp/guard-native-admission.stderr"
expect_in "42" "$tmp/guard-native-admission.stdout"
expect_warning "[process.native-report] native constructors retain their admission boundary" "$tmp/guard-native-admission.stderr"
if grep -Fq 'diagnostics::report-limit' "$tmp/guard-native-admission.stderr"; then
  echo "guard rendering re-admitted native output as foreign input" >&2
  exit 1
fi

# A declared path may name something `builtins.readFile` cannot read. Only a
# process can observe that, because the evaluator error is not catchable.
mkdir -p "$tmp/sources/directory"
ln -s directory "$tmp/sources/directory-link"
printf 'value = 1;\n' >"$tmp/sources/regular.nix"
ln -s regular.nix "$tmp/sources/regular-link.nix"
export NIX_DIAGNOSTICS_TEST_SOURCES="$tmp/sources"
if nix_eval unreadable-source >"$tmp/unreadable-source.stdout" 2>"$tmp/unreadable-source.stderr"; then
  echo "unreadable source error case unexpectedly succeeded" >&2
  exit 1
fi
for code_name in directory directory-link; do
  expect_in "[process.unreadable-source.$code_name]" "$tmp/unreadable-source.stderr"
done
expect_in "source unavailable; location only" "$tmp/unreadable-source.stderr"
expect_in "[process.unreadable-source.regular-link.nix]" "$tmp/unreadable-source.stderr"
expect_in "value = 1;" "$tmp/unreadable-source.stderr"
if grep -Fq -- "Is a directory" "$tmp/unreadable-source.stderr"; then
  echo "a declared directory aborted source loading" >&2
  sed 's/^/| /' "$tmp/unreadable-source.stderr" >&2
  exit 1
fi

printf 'ok\n'
