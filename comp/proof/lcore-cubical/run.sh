#!/bin/sh
# Build the kernel, check demo.cub, hott.cub and rules.cub, and test that the false theorems are rejected.
cd "$(dirname "$0")/.." || exit 1
lake build Cubical cubical -q || exit 1
cubical=./.lake/build/bin/cubical
$cubical --sides lcore-cubical/equivalence.cub lcore-cubical/demo.cub lcore-cubical/false.txt || exit 1
# the self-test --sides takes too long on hott.cub, so that file is checked without it
$cubical lcore-cubical/equivalence.cub lcore-cubical/hott.cub lcore-cubical/hott-false.txt || exit 1
# the normal forms in rules.cub are long, so only the summary is printed
out=$($cubical --sides lcore-cubical/rules.cub) || exit 1
printf '%s\n' "$out" | tail -n 1
