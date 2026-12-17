# WebP `Blender.put`: skip RGBA8 round-trip under transparent `src_over` pixels, 2026-12-17

`Blender.put` in `src/webp/Decoder.zig` converted every canvas row to RGBA8,
ran `blendPixel` per column, and converted the entire row back whenever the
canvas format was not `rgba8`. Outside `keep`, `blendPixel` leaves pixels under
`src[3] == 0` untouched, so converting the full row back round-tripped existing
canvas pixels through straight RGBA8. That corrupted premultiplied 8-bit pixels
(a valid VP8L `alpha = 0x80` pixel stored in `rgba8_premul` as
`{0x20, 0x05, 0x40, 0x80}` drifted to `{0x1f, 0x04, 0x3f, 0x80}` on the first
transparent `src_over` frame), quantized 16-bit and float canvases to 8 bits,
clamped HDR float samples, and collapsed CMYK channels.

## Fix

The landed fix adds **47 net production lines** in `src/webp/Decoder.zig` with
no SIMD and no gather/scatter:

- `put` splits each row around `keep`, copying `[keep.x, keep.x + keep.w)`
  directly with `from_rgba` (or `@memcpy` for `rgba8`) so disposal semantics
  stay exact even where `src[3] == 0`.
- Outside `keep`, `blendSpan` keeps the contiguous span path for `rgba8`,
  `bgra8`, `rgb8`, and `bgr8` (straight 8-bit formats that round-trip
  bit-identically through RGBA8 with SIMD kernels both ways).
- Every other format (premultiplied, 16-bit, float, gray, CMYK) runs
  out-of-line in 64-pixel chunks (`blendChunked`): all-transparent chunks skip
  entirely; chunks with no `0 < alpha < 255` pixels skip `to_rgba` and
  `blendPixel`; chunks with no `alpha == 0` pixels convert straight into `dst`;
  and mixed chunks with `alpha == 0` convert into a bounded 1 KiB local buffer
  (`tmp: [64 * 16]u8`) and copy back only pixels where `src[3] != 0` via a
  comptime `bpp` switch.

Memory trade: `Config.work_len` and `blendLen` are unchanged, and no heap
memory is allocated. Common-path stack usage (`rgba8`, `bgra8`, `rgb8`, `bgr8`)
is unchanged because `blendChunked` is out-of-line (`~1 KiB` stack on
non-straight formats only).

## Method and Verification

- **Workloads**: Seven valid 9-frame VP8L animated WebP files (1 key frame + 8
  `src_over` frames) decoded end-to-end through `webp.Decoder` into six common
  formats (`rgba8`, `bgra8`, `rgb8`, `rgba8_premul`, `rgba_f32`,
  `rgba_f32_premul`): uniform opacity (`transparent`, `opaque`, `translucent`),
  contiguous sprite runs (`mixed-runs`), 1-pixel alternating fragmentation
  (`frag-opaque`, `frag-mixed`) at 256×256, and a mixed 32×32 icon
  (`icon32-mixed`).
- **Compiler flags (Zig 0.17.1 `-M` check)**: `zig build-exe --help` notes that
  per-module settings reset after `-M`, so we tested `builtin.mode` and
  `builtin.cpu.model.name` on a second `-M` module; Zig 0.17.1 still inherited
  `fast(icelake_server)` from `-OReleaseFast -mcpu=native` before `-Mroot`.
  Both arms in the A/B and 4-way runs below pass `-OReleaseFast -mcpu=native`
  explicitly before both `-Mroot` and `-Mimage`, with `comptime` checks
  verifying `builtin.mode == .fast` in both modules.
- **Timing**: Fixed iteration counts across both arms (10 iterations for
  256×256 `transparent`/`opaque`, 6 iterations for 256×256
  `translucent`/`mixed-runs`/`frag-opaque`/`frag-mixed`, 200 iterations for
  32×32 `icon32-mixed`), 1 warmup decode plus best of 3 timed batches per round,
  interleaved across 10 rounds (alternating order per round) pinned to core 3
  (`taskset -c 3`) and compared with `benchstat`. Throughput is reported in
  MP/s over all 9 decoded frames per call.
- **Output checksums**: Wyhash checksums over all 42 format × workload output
  buffers matched bit-for-bit on **37/42 rows** between `d39e193` and the fix
  (all 21 `rgba8`/`bgra8`/`rgb8` rows, all 6 `opaque`/`translucent` rows across
  `rgba8_premul`/`rgba_f32`/`rgba_f32_premul`, and all 10
  `rgba_f32`/`rgba_f32_premul` rows whose Frame 0 came from 8-bit VP8L). The
  remaining **5/42 rows** are the `rgba8_premul` workloads containing
  `alpha == 0` (`transparent`, `mixed-runs`, `frag-opaque`, `frag-mixed`,
  `icon32-mixed`), which differ as expected because `d39e193` drifted Frame 0's
  premultiplied pixels through RGBA8.

Machine: Intel(R) Xeon(R) Processor @ 2.60GHz (4 threads, AVX-512), Linux
6.1.190+, Zig 0.17.1 ReleaseFast native on both modules.

## Results (10 interleaved rounds vs `d39e193`)

Median throughput in MP/s (`~` marks p ≥ 0.05):

| format            | transparent              | opaque                   | translucent           | mixed-runs             | frag-opaque            | frag-mixed            | icon32-mixed          |
| ----------------- | ------------------------ | ------------------------ | --------------------- | ---------------------- | ---------------------- | --------------------- | --------------------- |
| `rgba8`           | 256.1 → 256.6 (~)        | 246.6 → 246.8 (~)        | 137.8 → 139.8 (~)     | 78.45 → 78.35 (~)      | 80.70 → 80.50 (~)      | 74.65 → 75.00 (~)     | 72.05 → 71.95 (~)     |
| `bgra8`           | 250.3 → 251.2 (~)        | 242.7 → 242.9 (~)        | 136.7 → 138.8 (+1.5%) | 78.15 → 78.50 (+0.5%)  | 80.30 → 80.40 (~)      | 74.45 → 74.65 (~)     | 70.50 → 70.40 (~)     |
| `rgb8`            | 232.9 → 232.4 (~)        | 224.6 → 225.0 (~)        | 128.0 → 129.4 (~)     | 72.95 → 73.25 (~)      | 75.20 → 74.45 (~)      | 69.70 → 69.60 (~)     | 65.80 → 65.85 (~)     |
| `rgba8_premul`    | 97.45 → 220.55 (+126.3%) | 96.25 → 205.25 (+113.3%) | 72.95 → 69.15 (-5.2%) | 51.00 → 58.35 (+14.4%) | 52.10 → 70.30 (+34.9%) | 49.30 → 46.80 (-5.1%) | 48.05 → 45.25 (-5.8%) |
| `rgba_f32`        | 153.4 → 230.1 (+50.0%)   | 149.1 → 189.1 (+26.9%)   | 93.10 → 86.80 (-6.8%) | 56.30 → 56.00 (-0.5%)  | 57.75 → 68.45 (+18.5%) | 53.85 → 50.35 (-6.5%) | 61.50 → 58.30 (-5.2%) |
| `rgba_f32_premul` | 77.35 → 220.25 (+184.7%) | 80.45 → 135.05 (+67.9%)  | 62.05 → 59.15 (-4.7%) | 46.40 → 56.10 (+20.9%) | 47.35 → 62.35 (+31.7%) | 44.90 → 42.85 (-4.6%) | 44.35 → 42.25 (-4.7%) |

Geomean across all 42 rows: **86.51 → 96.05 MP/s (+11.03%)**, **3.764 ms →
3.390 ms (-9.93%)**. Zero regressions across all 21 straight 8-bit rows
(`rgba8`, `bgra8`, `rgb8`).

## Measured tradeoffs across alternatives (6 interleaved rounds, core 3)

Four implementations were measured head-to-head on the same 42-row matrix with
explicit `-OReleaseFast -mcpu=native` on both modules and fixed iteration
counts (baseline geomean 86.53 MP/s):

| variant                               | net prod lines |             geomean vs `d39e193` | `bgra8`/`rgb8` frag | premul/f32 `frag-opaque` | premul/f32 `frag-mixed` | premul/f32 `icon32-mixed` |
| ------------------------------------- | -------------: | -------------------------------: | ------------------- | ------------------------ | ----------------------- | ------------------------- |
| `runs` (skip 0-runs, blend nz)        |            +40 |                   83.75 (-3.21%) | -33.7% to -52.6%    | -25.2% to +13.7%         | -9.0% to -43.4%         | ~0% to -23.9%             |
| **landed (`chunk` + comptime `bpp`)** |        **+47** | **96.17 (+11.14%; +11.03% 10r)** | **~0%**             | **+18.4% to +36.7%**     | **-4.2% to -6.1%**      | **~0% to -6.2%**          |
| `complex` (SIMD + gather/scatter)     |           +179 |                  101.2 (+16.90%) | ~0%                 | +22.1% to +46.0%         | +13.5% to +22.1%        | ~0% to +21.2%             |

- **Why `runs` loses on fragmented rows:** 1-pixel non-zero runs invoke
  `Converter.run(..., 1)` per pixel, hitting `convert.zig`'s out-of-line
  `padded` path or `Stages.run` overhead and dropping fragmented throughput by
  up to 52.6% (and regressing `rgba8/opaque` by 9.7%).
- **Why landed `chunk` beats `runs` and trades ~5.8% geomean vs `complex`:**
  Converting 64-pixel chunks keeps `Converter.run` at full SIMD/chunk width on
  fragmented rows while staying under 50 net production lines with no SIMD or
  gather/scatter. Compared with `complex`, it gives up ~5.8% geomean (+11.1% vs
  +16.9%) because mixed chunks still run `to_rgba`/`from_rgba` across all 64
  pixels (including `alpha == 0` pixels) before selective copy-back, and the
  scalar alpha scan costs 4.7–6.8% on all-translucent rows. In exchange, every
  `rgba8`, `bgra8`, and `rgb8` row stays flat or slightly faster (`complex`
  regressed `rgba8/opaque` by 2.1% and `rgba8/frag-opaque` by 4.4%).

## Raw `benchstat` output (10 interleaved rounds)

```text
                                       │    before    │                after                 │
                                       │    sec/op    │    sec/op     vs base                │
WebpBlend/rgba8/transparent               2.303m ± 2%   2.299m ±  1%        ~ (p=0.739 n=10)
WebpBlend/rgba8/opaque                    2.392m ± 4%   2.391m ±  3%        ~ (p=0.912 n=10)
WebpBlend/rgba8/translucent               4.279m ± 3%   4.219m ±  2%        ~ (p=0.075 n=10)
WebpBlend/rgba8/mixed-runs                7.523m ± 0%   7.532m ±  1%        ~ (p=0.684 n=10)
WebpBlend/rgba8/frag-opaque               7.310m ± 2%   7.328m ±  2%        ~ (p=0.315 n=10)
WebpBlend/rgba8/frag-mixed                7.898m ± 1%   7.867m ±  4%        ~ (p=0.353 n=10)
WebpBlend/rgba8/icon32-mixed              127.9µ ± 2%   128.1µ ±  2%        ~ (p=1.000 n=10)
WebpBlend/bgra8/transparent               2.356m ± 3%   2.347m ±  4%        ~ (p=0.912 n=10)
WebpBlend/bgra8/opaque                    2.430m ± 5%   2.428m ±  2%        ~ (p=0.579 n=10)
WebpBlend/bgra8/translucent               4.315m ± 5%   4.251m ±  5%        ~ (p=0.052 n=10)
WebpBlend/bgra8/mixed-runs                7.549m ± 2%   7.512m ±  0%   -0.48% (p=0.007 n=10)
WebpBlend/bgra8/frag-opaque               7.343m ± 2%   7.339m ±  2%        ~ (p=0.853 n=10)
WebpBlend/bgra8/frag-mixed                7.927m ± 2%   7.902m ±  1%        ~ (p=0.436 n=10)
WebpBlend/bgra8/icon32-mixed              130.8µ ± 2%   131.0µ ±  0%        ~ (p=0.739 n=10)
WebpBlend/rgb8/transparent                2.533m ± 1%   2.538m ±  0%        ~ (p=0.529 n=10)
WebpBlend/rgb8/opaque                     2.627m ± 1%   2.622m ±  1%        ~ (p=0.971 n=10)
WebpBlend/rgb8/translucent                4.607m ± 4%   4.556m ±  6%        ~ (p=0.105 n=10)
WebpBlend/rgb8/mixed-runs                 8.090m ± 2%   8.053m ±  6%        ~ (p=0.218 n=10)
WebpBlend/rgb8/frag-opaque                7.847m ± 2%   7.923m ±  1%        ~ (p=0.075 n=10)
WebpBlend/rgb8/frag-mixed                 8.463m ± 1%   8.473m ±  4%        ~ (p=0.684 n=10)
WebpBlend/rgb8/icon32-mixed               140.0µ ± 3%   139.9µ ± 18%        ~ (p=0.796 n=10)
WebpBlend/rgba8_premul/transparent        6.051m ± 5%   2.674m ±  2%  -55.81% (p=0.000 n=10)
WebpBlend/rgba8_premul/opaque             6.129m ± 4%   2.873m ±  2%  -53.12% (p=0.000 n=10)
WebpBlend/rgba8_premul/translucent        8.087m ± 3%   8.533m ± 13%   +5.52% (p=0.000 n=10)
WebpBlend/rgba8_premul/mixed-runs         11.57m ± 2%   10.11m ±  4%  -12.59% (p=0.000 n=10)
WebpBlend/rgba8_premul/frag-opaque       11.321m ± 3%   8.387m ±  2%  -25.92% (p=0.000 n=10)
WebpBlend/rgba8_premul/frag-mixed         11.96m ± 3%   12.61m ±  1%   +5.45% (p=0.000 n=10)
WebpBlend/rgba8_premul/icon32-mixed       191.9µ ± 2%   203.9µ ±  2%   +6.26% (p=0.000 n=10)
WebpBlend/rgba_f32/transparent            3.844m ± 3%   2.564m ±  2%  -33.31% (p=0.000 n=10)
WebpBlend/rgba_f32/opaque                 3.957m ± 3%   3.118m ±  7%  -21.20% (p=0.000 n=10)
WebpBlend/rgba_f32/translucent            6.336m ± 4%   6.793m ±  4%   +7.22% (p=0.000 n=10)
WebpBlend/rgba_f32/mixed-runs             10.48m ± 1%   10.53m ±  0%   +0.55% (p=0.029 n=10)
WebpBlend/rgba_f32/frag-opaque           10.212m ± 2%   8.615m ±  1%  -15.63% (p=0.000 n=10)
WebpBlend/rgba_f32/frag-mixed             10.95m ± 3%   11.72m ±  2%   +6.94% (p=0.000 n=10)
WebpBlend/rgba_f32/icon32-mixed           150.0µ ± 8%   158.2µ ±  2%   +5.47% (p=0.019 n=10)
WebpBlend/rgba_f32_premul/transparent     7.626m ± 7%   2.677m ±  0%  -64.89% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/opaque          7.335m ± 5%   4.366m ±  2%  -40.48% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/translucent     9.511m ± 1%   9.974m ±  3%   +4.87% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/mixed-runs      12.72m ± 1%   10.52m ±  1%  -17.28% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/frag-opaque    12.459m ± 3%   9.465m ±  1%  -24.03% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/frag-mixed      13.13m ± 4%   13.77m ±  1%   +4.82% (p=0.002 n=10)
WebpBlend/rgba_f32_premul/icon32-mixed    207.8µ ± 3%   218.1µ ±  1%   +4.95% (p=0.000 n=10)
geomean                                   3.764m        3.390m         -9.93%

                                       │   before   │                 after                 │
                                       │    MP/s    │     MP/s      vs base                 │
WebpBlend/rgba8/transparent              256.1 ± 2%    256.6 ±  1%         ~ (p=0.726 n=10)
WebpBlend/rgba8/opaque                   246.6 ± 4%    246.8 ±  3%         ~ (p=0.896 n=10)
WebpBlend/rgba8/translucent              137.8 ± 3%    139.8 ±  2%         ~ (p=0.072 n=10)
WebpBlend/rgba8/mixed-runs               78.45 ± 0%    78.35 ±  1%         ~ (p=0.696 n=10)
WebpBlend/rgba8/frag-opaque              80.70 ± 2%    80.50 ±  2%         ~ (p=0.342 n=10)
WebpBlend/rgba8/frag-mixed               74.65 ± 1%    75.00 ±  3%         ~ (p=0.342 n=10)
WebpBlend/rgba8/icon32-mixed             72.05 ± 2%    71.95 ±  2%         ~ (p=0.926 n=10)
WebpBlend/bgra8/transparent              250.3 ± 3%    251.2 ±  4%         ~ (p=0.956 n=10)
WebpBlend/bgra8/opaque                   242.7 ± 5%    242.9 ±  2%         ~ (p=0.618 n=10)
WebpBlend/bgra8/translucent              136.7 ± 5%    138.8 ±  4%    +1.50% (p=0.050 n=10)
WebpBlend/bgra8/mixed-runs               78.15 ± 2%    78.50 ±  0%    +0.45% (p=0.005 n=10)
WebpBlend/bgra8/frag-opaque              80.30 ± 1%    80.40 ±  2%         ~ (p=0.809 n=10)
WebpBlend/bgra8/frag-mixed               74.45 ± 2%    74.65 ±  1%         ~ (p=0.378 n=10)
WebpBlend/bgra8/icon32-mixed             70.50 ± 2%    70.40 ±  0%         ~ (p=0.588 n=10)
WebpBlend/rgb8/transparent               232.9 ± 1%    232.4 ±  0%         ~ (p=0.565 n=10)
WebpBlend/rgb8/opaque                    224.6 ± 1%    225.0 ±  1%         ~ (p=0.956 n=10)
WebpBlend/rgb8/translucent               128.0 ± 4%    129.4 ±  6%         ~ (p=0.101 n=10)
WebpBlend/rgb8/mixed-runs                72.95 ± 2%    73.25 ±  5%         ~ (p=0.206 n=10)
WebpBlend/rgb8/frag-opaque               75.20 ± 2%    74.45 ±  2%         ~ (p=0.065 n=10)
WebpBlend/rgb8/frag-mixed                69.70 ± 1%    69.60 ±  4%         ~ (p=0.749 n=10)
WebpBlend/rgb8/icon32-mixed              65.80 ± 2%    65.85 ± 15%         ~ (p=0.780 n=10)
WebpBlend/rgba8_premul/transparent       97.45 ± 5%   220.55 ±  2%  +126.32% (p=0.000 n=10)
WebpBlend/rgba8_premul/opaque            96.25 ± 4%   205.25 ±  1%  +113.25% (p=0.000 n=10)
WebpBlend/rgba8_premul/translucent       72.95 ± 3%    69.15 ± 11%    -5.21% (p=0.000 n=10)
WebpBlend/rgba8_premul/mixed-runs        51.00 ± 2%    58.35 ±  4%   +14.41% (p=0.000 n=10)
WebpBlend/rgba8_premul/frag-opaque       52.10 ± 3%    70.30 ±  2%   +34.93% (p=0.000 n=10)
WebpBlend/rgba8_premul/frag-mixed        49.30 ± 3%    46.80 ±  1%    -5.07% (p=0.000 n=10)
WebpBlend/rgba8_premul/icon32-mixed      48.05 ± 2%    45.25 ±  2%    -5.83% (p=0.000 n=10)
WebpBlend/rgba_f32/transparent           153.4 ± 3%    230.1 ±  2%   +49.95% (p=0.000 n=10)
WebpBlend/rgba_f32/opaque                149.1 ± 3%    189.1 ±  7%   +26.87% (p=0.000 n=10)
WebpBlend/rgba_f32/translucent           93.10 ± 4%    86.80 ±  3%    -6.77% (p=0.000 n=10)
WebpBlend/rgba_f32/mixed-runs            56.30 ± 1%    56.00 ±  0%    -0.53% (p=0.024 n=10)
WebpBlend/rgba_f32/frag-opaque           57.75 ± 2%    68.45 ±  1%   +18.53% (p=0.000 n=10)
WebpBlend/rgba_f32/frag-mixed            53.85 ± 3%    50.35 ±  2%    -6.50% (p=0.000 n=10)
WebpBlend/rgba_f32/icon32-mixed          61.50 ± 7%    58.30 ±  2%    -5.20% (p=0.019 n=10)
WebpBlend/rgba_f32_premul/transparent    77.35 ± 6%   220.25 ±  0%  +184.74% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/opaque         80.45 ± 5%   135.05 ±  2%   +67.87% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/translucent    62.05 ± 1%    59.15 ±  3%    -4.67% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/mixed-runs     46.40 ± 0%    56.10 ±  1%   +20.91% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/frag-opaque    47.35 ± 3%    62.35 ±  1%   +31.68% (p=0.000 n=10)
WebpBlend/rgba_f32_premul/frag-mixed     44.90 ± 4%    42.85 ±  1%    -4.57% (p=0.001 n=10)
WebpBlend/rgba_f32_premul/icon32-mixed   44.35 ± 3%    42.25 ±  1%    -4.74% (p=0.000 n=10)
geomean                                  86.51         96.05         +11.03%
```
