#!/usr/bin/env bash
# Evaluate the expression suite with the ambient evaluator and no flake
# indirection. This runs on every supported Nix release, needs no inputs, and
# always sees the working tree rather than the last commit.
#
# The suite uses pipe syntax, so an evaluator without it (currently Lix) must go
# through the pinned upstream Nix instead:
#
#   nix --accept-flake-config run '.?dir=tests#test'
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec nix --extra-experimental-features "nix-command pipe-operators" \
  eval --impure --raw \
  --expr "(import ${root}/tests { diagnostics = import ${root}/src; }).status"
