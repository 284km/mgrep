# Pain found while building mgrep

The point of this tool. Everything below is measured, not guessed
(94 MB log file, 1.2 M lines; `grep` needs 1 MB and 0.18 s).

## P1 — no streaming file input (fixed upstream, v0.1.59)

`read_file` loads a whole file into one string, and splitting it into
lines copies every line and allocates a cons cell per line. Grepping the
94 MB log peaked at **1.26 GB of RSS** — thirteen times the input. This
forced `file_open` / `file_read_line` / `file_close` into the language:
an open read handle streaming one line at a time, with EOF as option
`None` rather than the ambiguous `""` sentinel that the stdin
`read_line` uses.

## P2 — the CPS matcher allocates before it tests (worked around here)

Streaming alone made things WORSE: **2.4 GB**. Isolation measurements
(pattern `z`: 99 MB; pattern `zq`: 2.0 GB) pinned it: a sequence node
allocates its continuation closure on entry — before testing whether the
first character even matches — and the bump arena never frees, so a
naive every-position scan costs ~20 bytes per scanned byte. The
workaround is what real greps do: skip to positions where the first
literal byte matches (memchr-style) and try only position 0 for
anchored patterns. That collapses the churn to actual match candidates:
**100 MB, 1.8 s**.

## P3 — line strings accumulate (open, now with a number)

The remaining 100 MB is almost exactly the file size: every line string
is allocated in the program-lifetime region and never reclaimed, even
though each line is dead after its match test. This is the language's
known strings-lifetime hole (strings cannot be region-scoped), and mgrep
gives it its cleanest forcing number yet: a streaming line processor
should run in O(longest line), and today it runs in O(file).

## P4 — the SIMD ops only speak `bytes`, and a line tool holds `str`

`u8x16_first_true` (mere v0.1.435) made a literal prefilter worth writing:
one vector compare per 16 bytes, and the lane that matched comes back as an
index instead of costing sixteen scalar loads. `rx_match` uses it now.

But `u8x16_load` reads `bytes` and a line is a `str`, so the line is copied
once per call to cross the boundary — **paid per line whether or not the
line contains a candidate**. Measured over 81 MB with a pattern that never
matches, best of three:

| corpus | scalar prefilter | u8x16 prefilter |
|---|---|---|
| 80-character lines | 0.15 s | 0.09 s |
| 8000-character lines | 0.11 s | 0.04 s |

Same bytes, same work, a hundredth as many `bytes_of_str` calls in the
second row — and nearly twice the speedup. **The copy is eating about 40%
of the available win at ordinary line lengths.**

An 8 MB corpus showed no difference at all between the two prefilters; the
whole effect was inside the timer's resolution. The number that mattered
only appeared at ten times the input.

Upstream candidates, in the order they seem worth having: a `str`-taking
load (`str` is a length-prefixed byte buffer, so the load is the same
instruction), or a `bytes_of_str` that does not copy. Neither is obviously
right — the first adds a twin for every byte-taking SIMD op, the second
needs a lifetime story — which is why this is written down rather than
patched.

## Small papercuts

- No `is_dir`: directory detection is `try_or` over `list_dir` — an
  exception-driven filesystem predicate.
- stdin `read_line` returns `""` at EOF, ambiguous with empty lines
  (the new `file_read_line` returns option instead; stdin mode of this
  tool treats an empty line as end of input).
