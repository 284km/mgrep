#!/bin/sh
# verify.sh — mgrep against grep, on a real tree.
#
# The claim in the README is that the output is line-for-line identical to
# `grep -rn` on real input. That claim had no check: this repository had a
# source file, a README and a pain log, and nothing that ran.
#
# The oracle is grep(1) itself, which is the right one here -- the tool exists
# to be a grep, so agreeing with grep IS the specification. Patterns are chosen
# to reach the different parts of the engine rather than to be realistic: a
# literal, a class, an alternation, an anchor, a star, and a pattern that
# matches nothing (a search that finds nothing is a different code path from
# one that finds something, and the second is the one that gets tested).
#
# Paths: mgrep prints the path it was given, so the tree is passed as a
# relative path and both sides are compared verbatim.
#
# Usage:
#   sh verify.sh [tree]        default: the mere checkout's docs, else this repo
# Environment:
#   MERE   mere binary (default: `mere` on PATH)

set -u

MERE=${MERE:-mere}
TREE=${1:-.}
CC=$(command -v clang || command -v cc || true)
[ -n "$CC" ] || { echo "verify: no C compiler"; exit 1; }
command -v "$MERE" >/dev/null 2>&1 || [ -x "$MERE" ] || { echo "verify: no mere ($MERE)"; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

"$MERE" -c mgrep.mere > "$TMP/mg.c" 2>"$TMP/emit.err" || {
  echo "FAIL verify: mere refused mgrep.mere — $(head -1 "$TMP/emit.err")"; exit 1; }
$CC -O2 -w "$TMP/mg.c" -o "$TMP/mgrep" 2>>"$TMP/emit.err" || {
  echo "FAIL verify: the emitted C did not build — $(tail -1 "$TMP/emit.err")"; exit 1; }

fail=0
checked=0
found_any=0

for pat in 'region' '[0-9]+ bytes' 'the|and' '^## ' 'ab*c' 'zqxjv'; do
  "$TMP/mgrep" "$pat" "$TREE" 2>/dev/null | sort > "$TMP/mine"
  grep -rnE "$pat" "$TREE" 2>/dev/null | sort > "$TMP/theirs"
  if cmp -s "$TMP/mine" "$TMP/theirs"; then
    n=$(wc -l < "$TMP/mine" | tr -d ' ')
    [ "$n" -gt 0 ] && found_any=1
    printf '  ok    %-16s %s lines\n' "$pat" "$n"
  else
    printf '  FAIL  %-16s mgrep %s lines, grep %s lines\n' "$pat" \
      "$(wc -l < "$TMP/mine" | tr -d ' ')" "$(wc -l < "$TMP/theirs" | tr -d ' ')"
    diff "$TMP/mine" "$TMP/theirs" | head -4 | sed 's/^/        /'
    fail=1
  fi
  checked=$((checked + 1))
done

# Every pattern matching nothing would compare two empty files and pass, which
# is the way this check fails silently.
if [ "$found_any" = 0 ]; then
  echo "FAIL verify: no pattern matched anything in $TREE — the comparisons were all empty"
  fail=1
fi

if [ "$fail" = 0 ]; then
  echo "verify: ok ($checked patterns against grep -rnE, on $TREE)"
  exit 0
fi
exit 1
