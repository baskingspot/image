# Empty rows in PixelBuffer

`check` accepts a zero-width buffer with no storage, including the one
`sub` returns at the right edge. `row` must return an empty slice before
using its stride. Does that check cost throughput on nonempty rows?
Benchstat found no significant difference on any of three sizes.

Zig 0.17.1 ReleaseFast with LLVM, native Intel Xeon @ 2.60 GHz in an orb,
`taskset -c 0`. Compared `54c6c472` with the `src/pixel.zig` fix alone.
Two shared libraries called `convertBuffer` from RGBA8 to BGRA8, with the
same buffers and runtime dimensions, alternating which ran first. Checked
every byte against a red/blue swap, including unchanged padding. The narrow
case has 12 padding bytes per row; the others are packed. Each sample did
floor(120 million / pixels per image) conversions after two warmup rounds.
The input was pseudorandom (Python Random seed 12); the swap has no
data-dependent branches. The fix needs no additional storage.

```text
               │ .amp/in/orb-backup/before.txt │    .amp/in/orb-backup/after.txt     │
               │             MP/s              │     MP/s      vs base               │
Swap/16x16                        4.337k ±  8%   4.257k ±  2%       ~ (p=0.478 n=12)
Swap/37x513                       6.166k ±  4%   6.174k ± 14%       ~ (p=0.410 n=12)
Swap/1920x1080                    3.248k ± 11%   3.462k ±  3%       ~ (p=0.128 n=12)
geomean                           4.429k         4.498k        +1.57%
```
