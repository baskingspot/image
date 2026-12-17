# Debug-only tests: 11.864 s warm

The final `just test` took 23.817 s rebuilding all four test binaries and
11.864 s on repeat (11.678 s for 302 units, cached fuzz seeds). The warm
baseline was 13.226 s. These are single wall-time samples, not medians.
All tests now use Debug, including both the small and large GIF spill
tests and all 200000 bytes of each long LZW encoder input.

## Intermediate experiment with smaller Debug fixtures

Zig 0.17.1 in the flake, four-CPU Intel Xeon @ 2.60 GHz Linux orb.
Alternated the native Debug unit executable at 54c6c47 and the experimental
one three times on CPU 2 (`taskset -c 2`, `--seed=0x287ed909 --slowest=301`).
The `--list` outputs matched. All 301 passed on each run. Raw testingx
times in ms, excluding compilation and startup:

| Run      | Units | GIF LZW decode | GIF LZW encode | GIF spill |
| -------- | ----: | -------------: | -------------: | --------: |
| Before 1 | 13131 |        1256.40 |         785.26 |    948.21 |
| After 1  | 10234 |         191.16 |          96.87 |      1.35 |
| Before 2 | 13158 |        1253.63 |         787.71 |    932.65 |
| After 2  | 10229 |         187.65 |          97.27 |      1.39 |
| Before 3 | 12998 |        1258.84 |         788.03 |    970.41 |
| After 3  | 10335 |         185.99 |         100.20 |      1.37 |

In that experiment the median unit run fell 22%. The median sum of those three tests went
from 2989.87 to 287.56 ms. These are fixture savings, not codec throughput.
Both LZW tests reuse scratch. The decoder's string dictionary now checks
that noise at each width from 1 through 8 actually triggers the requested
clear, including after 100 codes at capacity. It no longer repeats clear
policies for short patterns. The encoder still checks all 4200 prefixes;
the experiment used 48000 bytes for its long cases.

The 7×9 exact GIF round trips with zero, one, two plus a spare byte, and
nine rows of index storage, in both row orders. The experiment omitted
the 1300×2300 public layout check from Debug. In a scratch copy, repeating the last
kept row at the first remapped row failed at byte 28 with seven bytes of
index storage, as expected.

## Switching focus reuses the full unit binary

Single Bash `time` observations inside the flake, unpinned. The original
unit seed was random.

Choosing `Resizer streams rows` with `just test` cost 984 ms for a new
compile filter and 53 ms on repeat. With the full Debug binary already
built, `just test-unit --filter='Resizer streams rows' --slowest=1` took
64 ms, then `--filter=png.Decoder --seed=42` took 422 ms for 11 tests,
then switching back took 62 ms. All three compile steps hit cache. The
runner reported seed 0x2a on override. A filter matching nothing failed.
Use the compile filter after edits when a smaller binary is cheaper.

## Debug can mask stale PNG state

A separate ReleaseFast check cost 35.446 s wall with a fresh compile and
370 ms warm. It is not part of the local or CI test graph.
In an isolated copy, removing the lazy and level-6 finder clears from
compress's flate Writer passed Debug but failed Fast with the same seed
0x287ed909: effort fast, still image, work history 4, expected 9126 bytes,
found 9113. The Debug test still checks the two-pass PNG contract used by ICO.
