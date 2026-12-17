# All 346 Debug tests in 1.44 seconds with a warm build

Zig 0.17.1, Intel Xeon @ 2.60 GHz Linux orb with four logical CPUs. The
baseline includes the 27 known-answer tests. The testingx seed was
`0x287ed909`. Times in seconds, inside the dev shell:

| Measurement                                                  | Before | After |
| ------------------------------------------------------------ | -----: | ----: |
| Serial execution, testingx summary                           | 11.745 | 4.656 |
| Warm `time just test-unit`, median of five                   |        | 1.442 |
| Warm `time just test`, including examples, cached fuzz seeds | 11.993 | 1.735 |

The five unit command wall times were 1.408, 1.442, 1.383, 1.454 and 1.455.
The other rows are single observations. A source edit still pays for Zig
compilation and uncached fuzz seeds. `just test-unit --slowest=10` runs
serially to report one ranking. The default command runs four copies of
the same binary with disjoint selections, trading concurrent memory use
for elapsed time. The sorted test names matched the original binary's
`--list` exactly, including multiplicity.

## What the smaller inputs exercise

The tests keep the codec and option matrices, not the same random samples.
PNG and TIFF still test work memory left by previous encodes. PNG now checks
every whole-pixel row length up to 200 bytes for each filter and byte width.
WebP hits 256 and 257 distinct colors and crosses 64-pixel tiles on both
axes. JPEG XL keeps all 70 single-group round trips and four groups at
257×257, with different colors on both edges and the corner. GIF still
round-trips 1300×2300 through the public encoder in both row orders and
checks one byte short of full index storage separately.

In a scratch copy the suite failed when the first remapped GIF row repeated
the previous row, when PNG used the wrong delayed pixel for the second row,
and when WebP skipped differencing the last entry of a 256-color palette.
The WebP failure was at effort 0. A separate runner check failed each of
the four groups in turn and verified the command returned the failure.
