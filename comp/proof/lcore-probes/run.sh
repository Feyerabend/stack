#!/bin/sh
# Builds a copy of lcore in a temporary directory and shows which proofs of
# Empty it accepts. Changes nothing in the source directory.
#
#   ./run.sh [path to the core directory of the kernel]
set -eu
cd "$(dirname "$0")"
src=${1:-../../dev/formal/proof/code/core}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$src"/*.c "$src"/*.h "$tmp"
cc -std=c11 -O2 -o "$tmp/lcore" "$tmp"/*.c

open=0
for probe in fix:bad_fix trunc:bad_trunc russell:bad_russell; do
  file=${probe%%:*} name=${probe##*:}
  if "$tmp/lcore" < "$file.lcore" 2>&1 | grep -q "  $name : .*Empty"; then
    echo "OPEN    $file.lcore: the kernel accepts $name"
    open=$((open + 1))
  else
    echo "CLOSED  $file.lcore"
  fi
done
[ "$open" -eq 0 ]
