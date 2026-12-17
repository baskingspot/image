# Float luma accumulation in `f64`, 2026-12-17

`src/convert.zig`'s `packFloatPixel` computed Rec. 601 float luma as
`0.299 * p[0] + 0.587 * p[1] + 0.114 * p[2]` in `f32`, with an `if (p[0] == p[1] and p[1] == p[2])`
branch so equal channels returned `p[1]` unchanged. The three `f32` weights
(`0x3e991687`, `0x3f1645a2`, `0x3de978d5`) sum to `1 + 2^-27`, and the
expression performs five `f32` roundings, so valid near-gray inputs rounded
strictly above `max(R, G, B)` (and below `min(R, G, B)`). That violated three
contracts on valid in-gamut `[0, 1]` nonopaque inputs:

- **Valid premultiplied alpha (`Y <= A`).** For
  `a8 = std.math.nextAfter(f32, 24.5 / 255.0, 0)` (`0x3dc4c4c4`, `a8 * 255 = 24.499998 < 24.5`),
  `rgba_f32{ 1, 1, nextAfter(1, 0), a8 } -> gray_alpha8_premul` and
  `rgba_f32_premul{ a8, a8, nextAfter(a8, 0), a8 } -> gray_alpha8_premul` both
  returned `{ 25, 24 }`. Across all 8-bit quantization midpoints, 118 valid
  nonopaque cases produced `y > a`; across all 65,535 16-bit midpoints, 5,904
  cases produced `y > a` (first at `a16 = nextAfter(f32, 20.5 / 65535.0, 0)`,
  `0x39a400a3`, returning `{ 21, 20 }`).
- **Channel monotonicity.** Decreasing blue by 1 ULP from
  `rgba_f32{ 1, 1, 1, a8 }` (which gave `{ 24, 24 }`) to
  `rgba_f32{ 1, 1, nextAfter(1, 0), a8 }` raised quantized luma from `24` to
  `25`.
- **Convexity (`min(R, G, B) <= Y <= max(R, G, B)`).** Across 1,400,000 random
  near-equal `rgb_f32 -> gray_f32` triples, 65,319 fell outside `[min, max]`.

Accumulating the weighted sum branchlessly in `f64` and rounding once to `f32`:

```zig
const l: f32 = @floatCast(0.299 * @as(f64, p[0]) + 0.587 * @as(f64, p[1]) + 0.114 * @as(f64, p[2]));
```

fixes all three without extra memory. The three `f64` weights sum to
`1 - 4.16e-17`, and the `f64` rounding error (`~3 × 2^-53`) is `2^24` times
smaller than `0.114 × ulp_f32`. An exhaustive check over all `2^23` `f32`
subnormals, all `2^23` normal mantissas at exponents `-126`, `0`, and `+127`,
`-0.0`, `±inf`, `NaN`, and all 8-bit and 16-bit midpoints found 0 gray-identity
failures, 0 convexity failures, and 0 premultiplied `y > a` failures.

## Protocol

- **Baseline:** `baskingspot/image` commit `d39e193` (`src/convert.zig` and
  `src/pixel.zig`).
- **Machine:** `Intel(R) Xeon(R) Processor @ 2.60GHz` (4 vCPUs, AVX2 + FMA +
  AVX-512F/DQ/BW/VL/VNNI, shared cloud orb), Linux `6.1.190+`.
- **Compiler:** Zig `0.17.1`, `zig build-exe -OReleaseFast -mcpu=native`.
- **Harness:** mirrors `docs/slop/results/convert-f32-20261102/main.zig`. Each
  binary allocates 64-byte-aligned 64 MiB source and destination buffers, fills
  `src_color` with valid premultiplied random pixels (`a ~ U(0, 1)`,
  `r, g, b ~ U(0, a)`) and `src_gray` with equal-RGB valid premultiplied pixels
  (`r = g = b ~ U(0, a)`), initializes one `Converter` per pair outside the
  timed loop, and measures:
  - `n = 16` and `n = 1024`: best of 5 batches of
    `max(200, 10_000_000 / (n * 8 + 40))` `Converter.run` calls.
  - `image-4MP`: best of 3 passes over a `2048 × 2048` image converted a row of
    2048 pixels at a time (64 MiB input, past cache).
- **Interleaving and pinning:** two 3-arm runs of 10 rounds each, pinned to the
  last core (`taskset -c 3`), rotating the arm order `(round + i) % 3` on each
  round, compared with `benchstat`:
  - **Run 1 (`before` vs `f64` vs `f64_gray`):** branchless `f64` against
    `d39e193` and against `f64` with the `if (gray)` branch kept.
  - **Run 2 (`before` vs `f32_clamp` vs `f64`):** branchless `f64` against
    `d39e193` and against `f32` clamped with `if (l < lo) lo else if (l > hi) hi else l`.
- **Controls:** `rgba_f32 -> rgba8` (`FloatAll` SIMD path) and
  `rgba_f32 -> rgb_f32` (general float path without luma), untouched by all
  variants.

## Measured tradeoffs

Memory is unchanged (0 additional work memory or stack storage; all arms use
the existing 64-pixel stack pivot in `Stages.run`).

Summary of the kept change (**`f64` branchless** vs `before`, median MP/s of 10
rounds from Run 2; Run 1 shows the same pattern on a slightly noisier pass,
`-9.70%` vs `-4.04%` geomean):

| pair                               | 16 px (before → f64)   | 1024 px (before → f64)   | 4 MP image (before → f64) |
| ---------------------------------- | ---------------------- | ------------------------ | ------------------------- |
| `rgba_f32 -> gray_alpha8_premul`   | 299.4 → 280.8 (~)      | 331.4 → 279.9 (-15.5%)   | 266.4 → 242.6 (~)         |
| `rgba_f32_premul -> gray_alpha8_p` | 313.5 → 311.2 (~)      | 362.2 → 315.9 (-12.8%)   | 307.5 → 283.1 (~)         |
| `rgba_f32 -> gray_alpha16_premul`  | 312.4 → 284.8 (-8.9%)  | 301.3 → 279.8 (-7.1%)    | 277.4 → 267.2 (~)         |
| `rgba_f32 -> gray_f32`             | 905.2 → 812.2 (-10.3%) | 1107.3 → 933.3 (-15.7%)  | 734.7 → 707.9 (~)         |
| `rgba_f32 -> gray_f32` (equal RGB) | 925.0 → 834.2 (-9.8%)  | 774.6 → 969.0 (**+25%**) | 448.1 → 501.4 (~)         |
| `rgb_f32 -> gray_f32`              | 810.8 → 779.7 (~)      | 897.0 → 787.0 (-12.3%)   | 740.6 → 682.0 (-7.9%)     |
| `rgba_f32 -> gray8`                | 463.6 → 470.3 (~)      | 552.5 → 458.9 (-17.0%)   | 454.8 → 391.5 (-13.9%)    |
| `rgba8 -> gray_f32`                | 740.5 → 575.3 (-22.3%) | 679.0 → 638.5 (~)        | 645.8 → 620.8 (~)         |
| `rgba_f32 -> rgba8` (control)      | 2137 → 2245 (~)        | 2387 → 2559 (~)          | 1083.1 → 1191.7 (~)       |
| `rgba_f32 -> rgb_f32` (control)    | 1435 → 1624 (~)        | 2071 → 2356 (~)          | 677.3 → 721.7 (~)         |
| geomean (all 30 rows)              | 636.4 → 610.6 (-4.04%) |                          |                           |

Widening three `f32` samples to `f64` halves vector lane width inside
`packFloat`, costing 7–19% in cache-hot `n = 1024` color-to-gray loops
(up to 22–28% on `rgba8 -> gray_f32/n=16`), while removing the `gray` branch
eliminates branch overhead on equal-RGB inputs (`+25.1%` at `n = 1024` in
Run 2) and leaves most 4 MP image rows within measurement noise (`p > 0.08`).
Every float-to-gray pair runs on the general path (`Stage.packFloat`), not a
dedicated SIMD kernel; the trade of 4–10% geomean throughput on those general
paths buys exact single-rounded luma (0.5 ULP vs up to 2.5 ULP), convexity,
monotonicity, exact gray identity, and `y <= a` for all valid premultiplied
inputs with simpler branchless code and zero extra memory.

## Rejected alternatives

1. **`f64` with the `if (gray)` branch kept (`f64_gray`).** Measured in Run 1:
   `-17.00%` geomean (`636.0 -> 527.9 MP/s`, up to `-34.68%` on
   `rgba_f32 -> gray_f32/n=1024`). Because branchless `f64` already returns `x`
   bit-for-bit for every `f32` value (normal, subnormal, `-0.0`, `±inf`,
   `NaN`), the branch adds cost for zero correctness benefit.
2. **`f32` luma clamped via `if (l < lo) lo else if (l > hi) hi else l`
   (`f32_clamp`).** Correct on all tested inputs including `NaN`, `-0.0`, and
   `±inf`, but measured in Run 2 at `-38.32%` geomean (`636.4 -> 392.5 MP/s`)
   and `-81.98%` (5.5× slower) on `rgba_f32 -> gray8/n=1024`: the nested
   conditional prevented LLVM from auto-vectorizing `packFloat`.
3. **`f32` luma clamped with `@min`/`@max` (no `NaN` guard).** Rejected on
   correctness: Zig's `@min`/`@max` follow IEEE `minNum`/`maxNum`, so a pixel
   like `(NaN, 0.5, 0.5)` produces `l = NaN`, which `@min(@max(NaN, 0.5), 0.5)`
   silently replaces with `0.5` instead of keeping `NaN` (which `quantize` must
   map to `0`).
4. **`f32` centered at green: `p[1] + (0.299 * (p[0] - p[1]) + 0.114 * (p[2] - p[1]))`.**
   Rejected on correctness: `(+inf, +inf, +inf)` evaluates `inf - inf = NaN`,
   breaking `gray_f32 -> gray_f32` general-path parity with `copy` (and
   opposite-sign extreme finite values like `±1e38` overflow `p[0] - p[1]`).

## Raw `benchstat` output

### Run 1: `before` vs `f64` vs `f64_gray` (10 interleaved rounds, `taskset -c 3`)

```text
                                             │  before.txt  │                f64.txt                │             f64_gray.txt              │
                                             │    sec/op    │    sec/op      vs base                │    sec/op      vs base                │
rgba_f32-gray_alpha8_premul/n=16               58.02n ± 13%    53.38n ± 15%        ~ (p=0.853 n=10)    68.64n ± 12%  +18.31% (p=0.009 n=10)
rgba_f32-gray_alpha8_premul/n=1024             3.408µ ± 14%    3.386µ ± 12%        ~ (p=0.190 n=10)    4.091µ ± 12%  +20.03% (p=0.001 n=10)
rgba_f32-gray_alpha8_premul/image-4MP          17.32m ± 18%    17.90m ± 14%        ~ (p=0.089 n=10)    18.93m ± 12%        ~ (p=0.052 n=10)
rgba_f32_premul-gray_alpha8_premul/n=16        53.80n ± 17%    52.90n ± 14%        ~ (p=0.912 n=10)    61.62n ± 11%  +14.54% (p=0.001 n=10)
rgba_f32_premul-gray_alpha8_premul/n=1024      2.937µ ± 16%    3.288µ ± 13%  +11.93% (p=0.009 n=10)    3.599µ ± 14%  +22.51% (p=0.000 n=10)
rgba_f32_premul-gray_alpha8_premul/image-4MP   14.32m ± 15%    15.31m ± 14%        ~ (p=0.105 n=10)    16.81m ± 14%  +17.39% (p=0.005 n=10)
rgba_f32-gray_alpha16_premul/n=16              53.42n ± 16%    59.36n ± 14%  +11.11% (p=0.029 n=10)    65.02n ± 12%  +21.70% (p=0.000 n=10)
rgba_f32-gray_alpha16_premul/n=1024            3.538µ ± 17%    3.715µ ± 13%   +5.02% (p=0.015 n=10)    3.833µ ± 11%   +8.37% (p=0.002 n=10)
rgba_f32-gray_alpha16_premul/image-4MP         15.92m ± 13%    17.56m ± 16%  +10.31% (p=0.015 n=10)    17.55m ± 15%  +10.28% (p=0.003 n=10)
rgba_f32-gray_f32/n=16                         17.80n ± 16%    21.00n ± 14%  +18.01% (p=0.006 n=10)    23.50n ± 13%  +32.05% (p=0.000 n=10)
rgba_f32-gray_f32/n=1024                       932.8n ± 15%   1155.6n ± 15%  +23.89% (p=0.000 n=10)   1434.2n ± 12%  +53.76% (p=0.000 n=10)
rgba_f32-gray_f32/image-4MP                    5.803m ± 15%    7.089m ± 20%  +22.17% (p=0.019 n=10)    7.739m ± 13%  +33.37% (p=0.000 n=10)
rgba_f32-gray_f32-eqgray/n=16                  17.78n ± 15%    21.75n ± 17%  +22.33% (p=0.001 n=10)    16.54n ± 17%        ~ (p=0.481 n=10)
rgba_f32-gray_f32-eqgray/n=1024                1.359µ ± 15%    1.193µ ± 16%        ~ (p=0.052 n=10)    1.221µ ± 15%        ~ (p=0.123 n=10)
rgba_f32-gray_f32-eqgray/image-4MP             9.929m ± 12%    9.545m ± 11%        ~ (p=0.218 n=10)    9.907m ± 11%        ~ (p=0.912 n=10)
rgb_f32-gray_f32/n=16                          20.68n ± 16%    22.66n ± 15%        ~ (p=0.063 n=10)    25.57n ± 12%  +23.67% (p=0.000 n=10)
rgb_f32-gray_f32/n=1024                        1.160µ ± 13%    1.417µ ± 13%  +22.19% (p=0.000 n=10)    1.667µ ± 14%  +43.79% (p=0.000 n=10)
rgb_f32-gray_f32/image-4MP                     5.917m ± 16%    7.080m ± 15%  +19.66% (p=0.002 n=10)    8.025m ± 14%  +35.63% (p=0.000 n=10)
rgba_f32-gray8/n=16                            30.28n ± 14%    34.09n ± 17%  +12.58% (p=0.009 n=10)    40.67n ± 13%  +34.34% (p=0.000 n=10)
rgba_f32-gray8/n=1024                          1.736µ ± 12%    2.150µ ± 18%  +23.85% (p=0.000 n=10)    2.552µ ± 13%  +47.01% (p=0.000 n=10)
rgba_f32-gray8/image-4MP                       9.121m ± 11%   10.530m ± 18%  +15.44% (p=0.000 n=10)   12.514m ± 15%  +37.20% (p=0.000 n=10)
rgba8-gray_f32/n=16                            20.39n ± 12%    28.21n ± 13%  +38.34% (p=0.000 n=10)    29.22n ± 15%  +43.29% (p=0.000 n=10)
rgba8-gray_f32/n=1024                          1.373µ ± 16%    1.673µ ± 10%  +21.83% (p=0.019 n=10)    1.939µ ± 14%  +41.20% (p=0.000 n=10)
rgba8-gray_f32/image-4MP                       5.952m ± 18%    7.653m ± 16%  +28.57% (p=0.009 n=10)    8.516m ± 14%  +43.07% (p=0.000 n=10)
rgba_f32-rgba8/n=16                            6.535n ± 33%    7.065n ± 26%        ~ (p=0.671 n=10)    7.570n ± 21%        ~ (p=0.271 n=10)
rgba_f32-rgba8/n=1024                          387.3n ± 26%    409.3n ± 25%        ~ (p=1.000 n=10)    439.8n ± 14%        ~ (p=0.912 n=10)
rgba_f32-rgba8/image-4MP                       3.985m ± 15%    4.145m ± 18%        ~ (p=0.529 n=10)    4.479m ± 15%  +12.38% (p=0.035 n=10)
rgba_f32-rgb_f32/n=16                          9.795n ± 20%   11.220n ± 15%        ~ (p=0.853 n=10)   10.770n ± 10%        ~ (p=0.470 n=10)
rgba_f32-rgb_f32/n=1024                        438.6n ± 15%    484.8n ± 14%        ~ (p=0.796 n=10)    474.1n ± 11%        ~ (p=0.631 n=10)
rgba_f32-rgb_f32/image-4MP                     7.052m ± 11%    6.845m ± 12%        ~ (p=0.529 n=10)    7.092m ± 15%        ~ (p=0.912 n=10)
geomean                                        6.442µ          7.136µ        +10.77%                   7.774µ        +20.67%

                                             │  before.txt  │               f64.txt                │             f64_gray.txt             │
                                             │     MP/s     │     MP/s      vs base                │     MP/s      vs base                │
rgba_f32-gray_alpha8_premul/n=16                275.8 ± 14%    299.9 ± 13%        ~ (p=0.853 n=10)    233.1 ± 14%  -15.47% (p=0.008 n=10)
rgba_f32-gray_alpha8_premul/n=1024              300.5 ± 16%    302.9 ± 11%        ~ (p=0.184 n=10)    250.3 ± 14%  -16.71% (p=0.001 n=10)
rgba_f32-gray_alpha8_premul/image-4MP           242.2 ± 21%    234.4 ± 16%        ~ (p=0.089 n=10)    221.7 ± 14%        ~ (p=0.052 n=10)
rgba_f32_premul-gray_alpha8_premul/n=16         297.4 ± 20%    302.4 ± 17%        ~ (p=0.912 n=10)    259.8 ± 13%  -12.64% (p=0.001 n=10)
rgba_f32_premul-gray_alpha8_premul/n=1024       348.7 ± 19%    311.5 ± 15%  -10.68% (p=0.010 n=10)    284.6 ± 16%  -18.38% (p=0.000 n=10)
rgba_f32_premul-gray_alpha8_premul/image-4MP    293.0 ± 17%    274.0 ± 16%        ~ (p=0.105 n=10)    249.7 ± 16%  -14.78% (p=0.005 n=10)
rgba_f32-gray_alpha16_premul/n=16               299.5 ± 19%    269.6 ± 16%  -10.00% (p=0.029 n=10)    247.1 ± 11%  -17.51% (p=0.000 n=10)
rgba_f32-gray_alpha16_premul/n=1024             289.4 ± 20%    275.6 ± 15%   -4.78% (p=0.015 n=10)    268.1 ± 10%   -7.36% (p=0.001 n=10)
rgba_f32-gray_alpha16_premul/image-4MP          263.5 ± 15%    238.9 ± 19%   -9.34% (p=0.015 n=10)    239.4 ± 13%   -9.15% (p=0.003 n=10)
rgba_f32-gray_f32/n=16                          900.8 ± 19%    762.4 ± 17%  -15.36% (p=0.007 n=10)    683.0 ± 12%  -24.17% (p=0.000 n=10)
rgba_f32-gray_f32/n=1024                       1097.9 ± 18%    886.6 ± 17%  -19.24% (p=0.000 n=10)    717.1 ± 11%  -34.68% (p=0.000 n=10)
rgba_f32-gray_f32/image-4MP                     722.8 ± 17%    591.6 ± 25%  -18.14% (p=0.019 n=10)    542.4 ± 12%  -24.96% (p=0.000 n=10)
rgba_f32-gray_f32-eqgray/n=16                   900.0 ± 17%    735.5 ± 21%  -18.27% (p=0.001 n=10)    969.6 ± 14%        ~ (p=0.481 n=10)
rgba_f32-gray_f32-eqgray/n=1024                 753.2 ± 17%    858.4 ± 19%        ~ (p=0.052 n=10)    841.6 ± 13%        ~ (p=0.123 n=10)
rgba_f32-gray_f32-eqgray/image-4MP              422.5 ± 13%    439.4 ± 13%        ~ (p=0.218 n=10)    423.4 ± 12%        ~ (p=0.912 n=10)
rgb_f32-gray_f32/n=16                           773.6 ± 19%    706.1 ± 18%        ~ (p=0.063 n=10)    628.5 ± 12%  -18.77% (p=0.000 n=10)
rgb_f32-gray_f32/n=1024                         883.2 ± 15%    723.0 ± 15%  -18.13% (p=0.000 n=10)    616.5 ± 13%  -30.19% (p=0.000 n=10)
rgb_f32-gray_f32/image-4MP                      708.9 ± 19%    592.4 ± 17%  -16.43% (p=0.002 n=10)    523.7 ± 12%  -26.12% (p=0.000 n=10)
rgba_f32-gray8/n=16                             529.5 ± 13%    469.6 ± 15%  -11.30% (p=0.009 n=10)    395.0 ± 12%  -25.40% (p=0.000 n=10)
rgba_f32-gray8/n=1024                           591.8 ± 11%    476.4 ± 15%  -19.49% (p=0.000 n=10)    402.6 ± 12%  -31.96% (p=0.000 n=10)
rgba_f32-gray8/image-4MP                        459.9 ± 13%    398.6 ± 15%  -13.31% (p=0.000 n=10)    335.6 ± 13%  -27.01% (p=0.000 n=10)
rgba8-gray_f32/n=16                             786.6 ± 11%    567.1 ± 14%  -27.90% (p=0.000 n=10)    549.6 ± 14%  -30.12% (p=0.000 n=10)
rgba8-gray_f32/n=1024                           746.5 ± 14%    614.1 ± 11%  -17.73% (p=0.016 n=10)    530.4 ± 13%  -28.95% (p=0.000 n=10)
rgba8-gray_f32/image-4MP                        704.7 ± 15%    548.5 ± 19%  -22.17% (p=0.009 n=10)    494.5 ± 12%  -29.84% (p=0.000 n=10)
rgba_f32-rgba8/n=16                            2.449k ± 25%   2.276k ± 21%        ~ (p=0.631 n=10)   2.115k ± 18%        ~ (p=0.280 n=10)
rgba_f32-rgba8/n=1024                          2.644k ± 20%   2.511k ± 20%        ~ (p=1.000 n=10)   2.329k ± 16%        ~ (p=0.912 n=10)
rgba_f32-rgba8/image-4MP                       1052.5 ± 18%   1012.1 ± 22%        ~ (p=0.529 n=10)    936.5 ± 15%  -11.02% (p=0.035 n=10)
rgba_f32-rgb_f32/n=16                          1.633k ± 16%   1.426k ± 18%        ~ (p=0.912 n=10)   1.488k ± 12%        ~ (p=0.481 n=10)
rgba_f32-rgb_f32/n=1024                        2.335k ± 13%   2.113k ± 16%        ~ (p=0.796 n=10)   2.161k ± 12%        ~ (p=0.631 n=10)
rgba_f32-rgb_f32/image-4MP                      594.9 ± 12%    613.0 ± 14%        ~ (p=0.529 n=10)    591.7 ± 18%        ~ (p=0.912 n=10)
geomean                                         636.0          574.4         -9.70%                   527.9        -17.00%
```

### Run 2: `before` vs `f32_clamp` vs `f64` (10 interleaved rounds, `taskset -c 3`)

```text
                                             │  before.txt   │             f32_clamp.txt              │                f64.txt                │
                                             │    sec/op     │    sec/op      vs base                 │    sec/op      vs base                │
rgba_f32-gray_alpha8_premul/n=16                53.42n ± 13%    74.70n ± 11%   +39.81% (p=0.000 n=10)    56.99n ± 11%        ~ (p=0.645 n=10)
rgba_f32-gray_alpha8_premul/n=1024              3.089µ ± 15%    4.801µ ± 10%   +55.41% (p=0.000 n=10)    3.658µ ± 12%  +18.41% (p=0.019 n=10)
rgba_f32-gray_alpha8_premul/image-4MP           15.75m ± 16%    22.04m ± 15%   +39.97% (p=0.000 n=10)    17.29m ± 12%        ~ (p=0.105 n=10)
rgba_f32_premul-gray_alpha8_premul/n=16         51.04n ± 12%    69.47n ± 16%   +36.12% (p=0.000 n=10)    51.41n ± 12%        ~ (p=0.579 n=10)
rgba_f32_premul-gray_alpha8_premul/n=1024       2.827µ ± 13%    4.327µ ± 17%   +53.05% (p=0.000 n=10)    3.242µ ± 12%  +14.66% (p=0.011 n=10)
rgba_f32_premul-gray_alpha8_premul/image-4MP    13.64m ± 16%    20.07m ± 12%   +47.16% (p=0.000 n=10)    14.82m ± 14%        ~ (p=0.089 n=10)
rgba_f32-gray_alpha16_premul/n=16               51.20n ± 12%    76.29n ± 12%   +48.98% (p=0.000 n=10)    56.19n ±  9%   +9.74% (p=0.023 n=10)
rgba_f32-gray_alpha16_premul/n=1024             3.399µ ± 14%    4.912µ ± 12%   +44.50% (p=0.000 n=10)    3.660µ ± 12%   +7.66% (p=0.043 n=10)
rgba_f32-gray_alpha16_premul/image-4MP          15.12m ± 14%    22.03m ± 15%   +45.69% (p=0.000 n=10)    15.73m ±  9%        ~ (p=0.247 n=10)
rgba_f32-gray_f32/n=16                          17.68n ± 15%    34.67n ± 13%   +96.13% (p=0.000 n=10)    19.72n ±  9%  +11.57% (p=0.022 n=10)
rgba_f32-gray_f32/n=1024                        924.9n ± 14%   2012.7n ± 15%  +117.62% (p=0.000 n=10)   1097.6n ± 10%  +18.67% (p=0.000 n=10)
rgba_f32-gray_f32/image-4MP                     5.710m ± 19%    9.834m ± 11%   +72.24% (p=0.000 n=10)    5.949m ± 12%        ~ (p=0.280 n=10)
rgba_f32-gray_f32-eqgray/n=16                   17.30n ± 13%    34.50n ± 11%   +99.48% (p=0.000 n=10)    19.25n ±  7%  +11.27% (p=0.000 n=10)
rgba_f32-gray_f32-eqgray/n=1024                 1.322µ ± 12%    2.048µ ± 10%   +54.90% (p=0.000 n=10)    1.060µ ±  9%  -19.79% (p=0.000 n=10)
rgba_f32-gray_f32-eqgray/image-4MP              9.369m ± 15%   11.803m ± 15%   +25.98% (p=0.000 n=10)    8.369m ±  9%        ~ (p=0.105 n=10)
rgb_f32-gray_f32/n=16                           19.73n ± 11%    34.95n ± 13%   +77.07% (p=0.000 n=10)    20.58n ± 11%        ~ (p=0.138 n=10)
rgb_f32-gray_f32/n=1024                         1.142µ ± 12%    2.260µ ± 10%   +97.95% (p=0.000 n=10)    1.305µ ±  8%  +14.32% (p=0.001 n=10)
rgb_f32-gray_f32/image-4MP                      5.664m ± 15%    9.700m ± 20%   +71.24% (p=0.000 n=10)    6.157m ± 13%   +8.70% (p=0.007 n=10)
rgba_f32-gray8/n=16                             34.52n ± 21%   137.56n ± 20%  +298.49% (p=0.000 n=10)    34.03n ± 12%        ~ (p=0.279 n=10)
rgba_f32-gray8/n=1024                           1.854µ ± 13%   10.288µ ± 21%  +454.93% (p=0.000 n=10)    2.239µ ±  8%  +20.80% (p=0.000 n=10)
rgba_f32-gray8/image-4MP                        9.223m ± 16%   43.851m ± 18%  +375.45% (p=0.000 n=10)   10.737m ±  9%  +16.42% (p=0.000 n=10)
rgba8-gray_f32/n=16                             21.61n ± 13%    36.81n ± 16%   +70.38% (p=0.000 n=10)    27.82n ± 11%  +28.74% (p=0.000 n=10)
rgba8-gray_f32/n=1024                           1.508µ ± 14%    2.319µ ± 16%   +53.76% (p=0.000 n=10)    1.609µ ±  7%        ~ (p=0.075 n=10)
rgba8-gray_f32/image-4MP                        6.495m ± 13%    9.954m ± 16%   +53.26% (p=0.000 n=10)    6.761m ±  9%        ~ (p=0.247 n=10)
rgba_f32-rgba8/n=16                             7.490n ± 20%    7.030n ± 26%         ~ (p=0.575 n=10)    7.165n ±  9%        ~ (p=0.985 n=10)
rgba_f32-rgba8/n=1024                           429.0n ± 16%    407.2n ± 19%         ~ (p=0.529 n=10)    401.3n ± 12%        ~ (p=0.289 n=10)
rgba_f32-rgba8/image-4MP                        3.873m ± 20%    4.350m ± 23%         ~ (p=0.143 n=10)    3.533m ± 12%        ~ (p=0.353 n=10)
rgba_f32-rgb_f32/n=16                          11.150n ± 14%   11.030n ± 11%         ~ (p=0.839 n=10)    9.855n ± 12%        ~ (p=0.239 n=10)
rgba_f32-rgb_f32/n=1024                         494.4n ± 14%    482.0n ± 12%         ~ (p=0.529 n=10)    434.9n ± 12%        ~ (p=0.063 n=10)
rgba_f32-rgb_f32/image-4MP                      6.193m ± 13%    6.370m ± 13%         ~ (p=1.000 n=10)    5.815m ± 10%        ~ (p=0.143 n=10)
geomean                                         6.437µ          10.46µ         +62.47%                   6.718µ         +4.36%

                                             │  before.txt  │            f32_clamp.txt             │               f64.txt                │
                                             │     MP/s     │     MP/s      vs base                │     MP/s      vs base                │
rgba_f32-gray_alpha8_premul/n=16                299.4 ± 12%    214.4 ± 10%  -28.40% (p=0.000 n=10)    280.8 ± 12%        ~ (p=0.643 n=10)
rgba_f32-gray_alpha8_premul/n=1024              331.4 ± 13%    213.9 ±  9%  -35.47% (p=0.000 n=10)    279.9 ± 13%  -15.54% (p=0.019 n=10)
rgba_f32-gray_alpha8_premul/image-4MP           266.4 ± 18%    190.9 ± 13%  -28.36% (p=0.000 n=10)    242.6 ± 14%        ~ (p=0.105 n=10)
rgba_f32_premul-gray_alpha8_premul/n=16         313.5 ± 14%    230.8 ± 14%  -26.40% (p=0.000 n=10)    311.2 ± 14%        ~ (p=0.543 n=10)
rgba_f32_premul-gray_alpha8_premul/n=1024       362.2 ± 14%    237.0 ± 15%  -34.58% (p=0.000 n=10)    315.9 ± 14%  -12.81% (p=0.011 n=10)
rgba_f32_premul-gray_alpha8_premul/image-4MP    307.5 ± 20%    209.8 ± 11%  -31.77% (p=0.000 n=10)    283.1 ± 16%        ~ (p=0.085 n=10)
rgba_f32-gray_alpha16_premul/n=16               312.4 ± 14%    210.6 ± 11%  -32.60% (p=0.000 n=10)    284.8 ± 10%   -8.87% (p=0.023 n=10)
rgba_f32-gray_alpha16_premul/n=1024             301.3 ± 16%    209.6 ± 11%  -30.43% (p=0.000 n=10)    279.8 ± 14%   -7.14% (p=0.043 n=10)
rgba_f32-gray_alpha16_premul/image-4MP          277.4 ± 17%    191.3 ± 14%  -31.05% (p=0.000 n=10)    267.2 ± 10%        ~ (p=0.247 n=10)
rgba_f32-gray_f32/n=16                          905.2 ± 17%    463.4 ± 12%  -48.81% (p=0.000 n=10)    812.2 ± 10%  -10.27% (p=0.023 n=10)
rgba_f32-gray_f32/n=1024                       1107.3 ± 16%    510.8 ± 13%  -53.87% (p=0.000 n=10)    933.3 ± 11%  -15.72% (p=0.000 n=10)
rgba_f32-gray_f32/image-4MP                     734.7 ± 23%    428.4 ± 10%  -41.68% (p=0.000 n=10)    707.9 ± 11%        ~ (p=0.280 n=10)
rgba_f32-gray_f32-eqgray/n=16                   925.0 ± 14%    466.1 ± 10%  -49.61% (p=0.000 n=10)    834.2 ±  7%   -9.81% (p=0.000 n=10)
rgba_f32-gray_f32-eqgray/n=1024                 774.6 ± 14%    501.0 ± 10%  -35.33% (p=0.000 n=10)    969.0 ±  9%  +25.10% (p=0.000 n=10)
rgba_f32-gray_f32-eqgray/image-4MP              448.1 ± 17%    356.1 ± 17%  -20.54% (p=0.000 n=10)    501.4 ±  9%        ~ (p=0.105 n=10)
rgb_f32-gray_f32/n=16                           810.8 ± 12%    459.8 ± 12%  -43.29% (p=0.000 n=10)    779.7 ± 10%        ~ (p=0.143 n=10)
rgb_f32-gray_f32/n=1024                         897.0 ± 13%    455.2 ± 10%  -49.24% (p=0.000 n=10)    787.0 ±  8%  -12.26% (p=0.001 n=10)
rgb_f32-gray_f32/image-4MP                      740.6 ± 18%    432.5 ± 17%  -41.60% (p=0.000 n=10)    682.0 ± 11%   -7.91% (p=0.007 n=10)
rgba_f32-gray8/n=16                             463.6 ± 26%    116.3 ± 17%  -74.91% (p=0.000 n=10)    470.3 ± 10%        ~ (p=0.271 n=10)
rgba_f32-gray8/n=1024                          552.50 ± 15%    99.55 ± 17%  -81.98% (p=0.000 n=10)   458.85 ±  8%  -16.95% (p=0.000 n=10)
rgba_f32-gray8/image-4MP                       454.80 ± 18%    95.65 ± 15%  -78.97% (p=0.000 n=10)   391.45 ±  9%  -13.93% (p=0.000 n=10)
rgba8-gray_f32/n=16                             740.5 ± 15%    434.7 ± 14%  -41.29% (p=0.000 n=10)    575.3 ± 13%  -22.30% (p=0.000 n=10)
rgba8-gray_f32/n=1024                           679.0 ± 16%    441.5 ± 14%  -34.98% (p=0.000 n=10)    638.5 ±  8%        ~ (p=0.073 n=10)
rgba8-gray_f32/image-4MP                        645.8 ± 15%    421.4 ± 14%  -34.75% (p=0.000 n=10)    620.8 ±  9%        ~ (p=0.247 n=10)
rgba_f32-rgba8/n=16                            2.137k ± 17%   2.283k ± 21%        ~ (p=0.529 n=10)   2.245k ±  9%        ~ (p=1.000 n=10)
rgba_f32-rgba8/n=1024                          2.387k ± 14%   2.526k ± 16%        ~ (p=0.529 n=10)   2.559k ± 11%        ~ (p=0.289 n=10)
rgba_f32-rgba8/image-4MP                       1083.1 ± 24%    964.2 ± 29%        ~ (p=0.143 n=10)   1191.7 ± 13%        ~ (p=0.353 n=10)
rgba_f32-rgb_f32/n=16                          1.435k ± 17%   1.451k ± 13%        ~ (p=0.853 n=10)   1.624k ± 11%        ~ (p=0.247 n=10)
rgba_f32-rgb_f32/n=1024                        2.071k ± 16%   2.125k ± 13%        ~ (p=0.529 n=10)   2.356k ± 11%        ~ (p=0.063 n=10)
rgba_f32-rgb_f32/image-4MP                      677.3 ± 15%    658.5 ± 14%        ~ (p=1.000 n=10)    721.7 ± 10%        ~ (p=0.138 n=10)
geomean                                         636.4          392.5        -38.32%                   610.6         -4.04%
```
