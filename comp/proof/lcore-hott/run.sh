#!/bin/sh
# Builds the extended kernel in a temporary directory and checks it.
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -Wall -Wextra -O2 -o "$tmp/lcore" core/*.c
without_comments() { grep -v '^--' "$1" | grep -v '^[[:space:]]*$'; }

"$tmp/lcore" --test > "$tmp/test" 2>&1 || { grep -B2 'BUG\|FAIL' "$tmp/test"; exit 1; }
echo "self-test:  $(grep -o '[0-9]* passed, [0-9]* failed' "$tmp/test")"
grep -q ' 0 failed' "$tmp/test"

without_comments hott.lcore > "$tmp/proof"
if "$tmp/lcore" < "$tmp/proof" > "$tmp/out" 2>&1; then
  echo "hott.lcore: $(grep -c '^:let' "$tmp/proof") definitions accepted"
else
  grep -A3 'error\|failed' "$tmp/out"; exit 1
fi

n=0
without_comments checks.txt > "$tmp/checks"
while IFS= read -r line; do
  { cat "$tmp/proof"; printf '%s\n' "$line"; } > "$tmp/in"
  if "$tmp/lcore" < "$tmp/in" > "$tmp/out" 2>&1; then
    echo "FAIL: the kernel accepted  $line"; exit 1
  fi
  # the theorem must fail with a type error, not with a typo
  grep -q 'type error' "$tmp/out" || { echo "FAIL: no type error for  $line"; tail -3 "$tmp/out"; exit 1; }
  n=$((n + 1))
done < "$tmp/checks"
echo "checks.txt: $n false theorems rejected"
