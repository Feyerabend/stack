#!/bin/sh
# Runs shadowing.lark in every cek.py, cek.c and tac_vm.py in the repository.
# The right answer is 7. Works in temporary copies and changes nothing in the source directories.
#
#   ./run.sh [src directory ...]      without arguments: all copies in comp and lark
set -eu
cd "$(dirname "$0")"
here=$(pwd)
stack=$(cd ../../.. && pwd)
if [ $# -eq 0 ]; then
  set -- "$stack"/comp/dev/0[78]/src "$stack"/comp/repo/*/oracle "$stack"/lark/0[4-9]/src
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

bad=0
show() {
  if [ "$2" = 7 ]; then echo "OK    $1"
  else echo "FAIL  $1: $(printf '%s' "$2" | cut -c1-60)"; bad=$((bad + 1)); fi
}
i=0
for src in "$@"; do
  src=$(cd "$here" && cd "$src" && pwd)
  name=${src#"$stack"/}
  i=$((i + 1)); d=$tmp/$i; mkdir "$d"
  cp "$src"/*.py "$here/shadowing.lark" "$d"
  cd "$d"
  show "$name/cek.py" "$(python3 cek.py shadowing.lark 2>&1)"
  if [ -f tac_vm.py ]; then
    show "$name/tac_vm.py" "$(python3 tac_vm.py shadowing.lark 2>&1)"
  fi
  if [ -f "$src/cek.c" ]; then
    cp "$src"/*.c "$src"/*.h .
    # Some copies lack the C output; borrow it from comp/dev/07 then.
    emit=emit_c_ast.py run=larkrun.c
    [ -f "$emit" ] || emit=$stack/comp/dev/07/src/emit_c_ast.py
    [ -f "$run" ] || run=$stack/comp/dev/07/src/larkrun.c
    answer=$(python3 "$emit" shadowing.lark prog.c 2>&1 >/dev/null &&
             cc -std=c11 -O2 -w -I. cek.c "$run" prog.c -o prog -lm 2>&1 && ./prog 2>&1) || true
    show "$name/cek.c" "$answer"
  fi
done
[ "$bad" -eq 0 ]
