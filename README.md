# mgrep

A grep written in [Mere](https://merelang.org/), in pure Mere with no
external libraries: a backtracking regex engine, recursive directory
walking, and streaming per-line file input.

Needs **mere v0.1.435 or newer** — the literal prefilter uses
`u8x16_first_true`, and an older compiler reports it as an unbound
variable. The C backend is the one to build with; the RISC-V backends
refuse the SIMD op by name. Output is `grep -n` style
`path:lineno:line`, and on real trees it is line-for-line identical to
`grep -rn`.

```sh
# build (C backend) and search a tree
mere -c mgrep.mere > mg.c && clang -O2 mg.c -o mgrep
./mgrep 'v0\.1\.[0-9]+' src/
./mgrep '^fn [a-z_]+' lib/parser.mere

# or pipe stdin
cat access.log | ./mgrep 'status=5\d\d'
```

## What's implemented

**Regex**: literals, `.`, `*` `+` `?`, `[...]` classes with ranges and
negation, `^` / `$` anchors, `|` alternation, `(...)` grouping, and
`\d` `\w` `\s` escapes. The matcher is continuation-passing — backtracking
falls out of a continuation returning false — with two grep-style
prefilters: skip to positions where the first literal byte matches, and
try only position 0 for `^`-anchored patterns.

**Files**: directories recurse; files stream one line at a time through
`file_open` / `file_read_line` / `file_close` (a capability this tool
forced into the language — see PAIN.md); stdin streams through
`read_line`. Exit code 0 on any match, 1 on none, like grep.

## Why it exists

mgrep is a dogfood — a real program written to find out where the
language rubs. It rubbed three times, each with a number attached
(measured on a 94 MB log, 1.2 M lines; system grep does it in 1 MB):

| version | peak RSS | cause |
|---|---|---|
| whole-file `read_file` + split | 1.26 GB | 13x the file: whole string + a cons cell and line copy per line |
| streaming, naive scan | 2.4 GB | the CPS matcher allocates its continuation on sequence ENTRY — ~20 bytes of never-freed arena per scanned byte |
| streaming + prefilters | **100 MB** | ≈ the file itself: line strings accumulate in the program-lifetime region |

The first row forced the streaming file API into the language. The
second is why the prefilters exist. The third row is the honest
remainder — a clean forcing case for region-scoped strings, written up
in PAIN.md.

## Verifying

```sh
sh verify.sh <tree>      # six patterns, compared against `grep -rnE`
```

grep(1) is the right oracle here: the tool exists to be a grep, so agreeing
with grep is the specification. The patterns reach different parts of the
engine — a literal, a class, an alternation, an anchor, a star — and one that
matches nothing, because a search that finds nothing is a different path from
one that finds something. The check fails if *every* pattern comes back empty,
since two empty files compare equal.
