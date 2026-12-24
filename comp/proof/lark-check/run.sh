#!/bin/sh
# Builds larkcheck, checks right.lark, own.lark, literal.lark, measures.lark,
# wrong.lark, outside.lark and minus.lark, and runs run.lark. All theorems in theorems.lark must
# be proved, and none in false.lark. The theorems that can be written for lcore are also checked by
# the kernel in lcore-hott.
#
#   ./run.sh           only the files here
#   ./run.sh stack     also run.lark in Lark's interpreter, and all .lark files in the
#                      repository against Lark's own checker
set -eu
cd "$(dirname "$0")/.."
lake build larkcheck
check=.lake/build/bin/larkcheck

"$check" lark-check/right.lark lark-check/own.lark lark-check/literal.lark lark-check/measures.lark lark-check/wrong.lark lark-check/outside.lark | awk '
  /^  = / { if (++h < 5 && $0 != "  = accepted as a whole") { print "FAIL: file " h $0; bad = 1 }; next }
  /^  /   { n++; sub(/^  measure /, "  "); want = ($1 ~ /^bad_/) ? "rejected:" : ($1 ~ /^out_/) ? "outside:" : "accepted"
            if ($2 != want || (want == "rejected:" && $0 !~ /(a condition|what is promised about the answer) cannot be shown/)) { print "FAIL: " $0; bad = 1 } }
  END     { if (n != 130 || h != 6) { print "FAIL: " n " functions and measures, expected 130"; bad = 1 }
            if (!bad) print "OK    " n " functions and measures"; exit bad }'

"$check" lark-check/minus.lark | awk '
  /^  [a-z]/ { n++; if ($0 !~ (/^  bad_/ ? "rejected: - before" : "accepted$")) { print "FAIL: " $0; bad = 1 } }
  END        { if (n != 7) { print "FAIL: " n " minus signs, expected 7"; bad = 1 }
               if (!bad) print "OK    " n " minus signs"; exit bad }'

"$check" lark-check/theorems.lark lark-check/false.lark | awk '
  /^lark-check/ { want = /false/ ? "not proved:" : "proved$" }
  /^  = /       { if ($0 != "  = accepted as a whole") { print "FAIL: " $0; bad = 1 } }
  /^  theorem / { if (want ~ /^not/) f++; else t++
                  if ($0 !~ ("^  theorem [a-z_]*: " want)) { print "FAIL: " $0; bad = 1 } }
  END           { if (t != 12 || f != 18) { print "FAIL: " t " and " f " theorems, expected 12 and 18"; bad = 1 }
                  if (!bad) print "OK    " t " theorems proved, " f " turned down"; exit bad }'

# lcore FILE A N L: lcore must accept A theorems and turn down N with a type error, and L are left out.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -O2 -o "$tmp/lcore" lcore-hott/core/*.c
lcore() {
  "$check" --lcore "lark-check/$1" > "$tmp/terms"
  code=0
  grep '^:let\|^data' "$tmp/terms" | "$tmp/lcore" > "$tmp/out" 2> "$tmp/err" || code=$?
  sed -n 's/^-- theorem \([a-z_]*\)$/\1/p' "$tmp/terms" > "$tmp/names"
  yes=0; no=0
  while read -r t; do
    if grep -q "^>* *$t : " "$tmp/out"; then yes=$((yes + 1))
    elif grep -q "definition of '$t' failed" "$tmp/out"; then no=$((no + 1)); fi
  done < "$tmp/names"
  out=$(grep -c '^-- theorem .*: left out: ' "$tmp/terms" || true)
  if [ "$yes $no $out" != "$2 $3 $4" ] || [ $((no > 0)) != $((code > 0)) ] ||
     { [ $no -gt 0 ] && ! grep -q 'type error' "$tmp/err"; }; then
    echo "FAIL: lcore, $1: $yes accepted, $no turned down, $out left out; expected $2, $3 and $4"
    head -5 "$tmp/err"; exit 1
  fi
  echo "OK    lcore, $1: $yes accepted, $no turned down, $out left out"
}
lcore theorems.lark 7 0 5
lcore lcore.lark 14 0 0
lcore false.lark 0 2 16
"$check" lark-check/lcore.lark | awk '
  /^  theorem / { n++; if ($NF != "proved") { print "FAIL: " $0; bad = 1 } }
  END           { exit bad || n != 14 }'

"$check" --run lark-check/run.lark | sed -n 's/^  \(t_.*() = .*\)/\1/p' | diff lark-check/run.txt -
echo "OK    $(wc -l < lark-check/run.txt | tr -d ' ') runs"

if [ "${1:-}" = stack ]; then
  sed 's/.* = //' lark-check/run.txt > "$tmp/run"
  PYTHONDONTWRITEBYTECODE=1 python3 ../dev/08/src/cek.py lark-check/run.lark |
    diff "$tmp/run" -
  echo "OK    the same answers in Lark's interpreter"
  python3 lark-check/compare.py
fi
