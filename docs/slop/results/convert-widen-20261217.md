# Widening 8-bit samples, 2026-12-17

Multiplying by 257 repeats each byte on either endianness. Zig 0.17.1
spills and shifts a widened `@Vector(32, u16)` when casting it to bytes.
Duplicating bytes with `@shuffle` instead cut `widenAll` from 2,656 to
340 bytes native and 1,753 to 325 baseline, with neither the 2,104 nor
the 1,064 byte stack frame left. Peak RSS stayed at 10.7 MiB.

Intel Xeon 2.60 GHz, Ice Lake model 106, Linux, Zig 0.17.1 ReleaseFast.
`taskset -c 3`, driver on core 0, 50 ms samples, output 2048 bytes past a
page boundary. All output checksums agreed across variants and targets.
The row benchmark additionally checked both bytes against each input.

## Decoding

Ten interleaved rounds against `b0bfb73` (including the APNG transparency
fix). Decode 6–8 frame RGBA8 APNGs mixing full and partial frames with
fractional alpha, PngSuite images and synthetic PNG and QOI images to
16-bit channels. The controls replace rather than blend or stay at 8 bits.
Native APNG at 800×600 rose from 30.01 to 97.19 MP/s, PNG to RGBA16 from
40.22 to 406.53. Native controls did not move significantly. Baseline
QOI to RGBA8 fell 13.8%: the same 2,550 bytes of span instructions moved
from offset 32 to 0 modulo 64, so the control is sensitive to layout.

### native

```text
                                │   before    │                 after                 │
                                │    MP/s     │    MP/s      vs base                  │
ApngOver/icon-16x16               17.24 ± 15%    38.69 ± 2%   +124.42% (p=0.000 n=10)
ApngOver/icon-64x64               25.36 ±  8%    68.43 ± 2%   +169.83% (p=0.000 n=10)
ApngOver/anim-320x240             28.30 ± 11%    88.74 ± 0%   +213.57% (p=0.000 n=10)
ApngOver/anim-800x600             30.01 ±  9%    97.19 ± 1%   +223.84% (p=0.000 n=10)
ControlApngSource/anim-320x240    301.9 ±  1%    302.6 ± 0%          ~ (p=0.109 n=10)
PngTo16/pngsuite-basn6a08-32x32   36.97 ±  9%   182.45 ± 1%   +393.46% (p=0.000 n=10)
PngTo16/pngsuite-basn2c08-32x32   45.78 ±  9%   177.22 ± 0%   +287.07% (p=0.000 n=10)
PngTo16/pngsuite-basn0g08-32x32   112.8 ±  7%    285.8 ± 0%   +153.22% (p=0.000 n=10)
PngTo16/icon-16x16                25.03 ±  7%    53.82 ± 1%   +115.02% (p=0.000 n=10)
PngTo16/icon-64x64                35.58 ± 10%   165.74 ± 0%   +365.89% (p=0.000 n=10)
PngTo16/photo-800x600             40.22 ± 11%   406.53 ± 1%   +910.89% (p=0.000 n=10)
ControlPngRgba8/photo-800x600     452.6 ±  6%    453.3 ± 9%          ~ (p=0.516 n=10)
QoiTo16/basn6a08-32x32            42.39 ± 12%   447.42 ± 2%   +955.60% (p=0.000 n=10)
QoiTo16/icon-64x64                41.59 ± 11%   484.89 ± 2%  +1066.03% (p=0.000 n=10)
QoiTo16/photo-800x600             40.28 ± 11%   486.90 ± 1%  +1108.80% (p=0.000 n=10)
ControlQoiRgba8/photo-800x600     537.7 ±  2%    538.8 ± 2%          ~ (p=0.838 n=10)
geomean                           57.23          198.8        +247.43%
```

### baseline

```text
                                │   before   │                after                 │
                                │    MP/s    │    MP/s      vs base                 │
ApngOver/icon-16x16               17.63 ± 5%    36.81 ± 1%  +108.82% (p=0.000 n=10)
ApngOver/icon-64x64               25.05 ± 3%    70.65 ± 1%  +182.09% (p=0.000 n=10)
ApngOver/anim-320x240             26.81 ± 2%    90.65 ± 5%  +238.10% (p=0.000 n=10)
ApngOver/anim-800x600             28.68 ± 2%    98.79 ± 2%  +244.46% (p=0.000 n=10)
ControlApngSource/anim-320x240    267.5 ± 5%    265.1 ± 3%         ~ (p=0.143 n=10)
PngTo16/pngsuite-basn6a08-32x32   37.91 ± 5%   149.22 ± 3%  +293.62% (p=0.000 n=10)
PngTo16/pngsuite-basn2c08-32x32   47.28 ± 7%   156.82 ± 6%  +231.66% (p=0.000 n=10)
PngTo16/pngsuite-basn0g08-32x32   110.6 ± 2%    249.6 ± 3%  +125.70% (p=0.000 n=10)
PngTo16/icon-16x16                24.62 ± 2%    47.52 ± 0%   +93.01% (p=0.000 n=10)
PngTo16/icon-64x64                36.80 ± 2%   141.69 ± 2%  +284.97% (p=0.000 n=10)
PngTo16/photo-800x600             42.87 ± 3%   341.38 ± 2%  +696.33% (p=0.000 n=10)
ControlPngRgba8/photo-800x600     381.0 ± 1%    377.0 ± 1%    -1.05% (p=0.009 n=10)
QoiTo16/basn6a08-32x32            45.80 ± 3%   386.60 ± 1%  +744.20% (p=0.000 n=10)
QoiTo16/icon-64x64                44.61 ± 3%   415.53 ± 2%  +831.37% (p=0.000 n=10)
QoiTo16/photo-800x600             43.35 ± 6%   416.90 ± 3%  +861.72% (p=0.000 n=10)
ControlQoiRgba8/photo-800x600     536.9 ± 1%    463.0 ± 1%   -13.77% (p=0.000 n=10)
geomean                           57.07         177.5       +210.97%
```

## Converting rows

Eight interleaved rounds against `d39e193`, rotating arm order per row.
`tobytes32` uses `std.mem.toBytes` after multiplying, `shuf16` shuffles
16 bytes and `after` shuffles 32. The final `std.simd.iota` mask produced
the same instructions as the compile-time loop used here.

### native

```text
                                  │    before    │                tobytes32                 │                  shuf16                  │                  after                   │
                                  │     MP/s     │      MP/s       vs base                  │      MP/s       vs base                  │      MP/s       vs base                  │
WidenCall/gray8-gray16/16           1.468k ± 57%     1.526k ± 21%           ~ (p=0.574 n=8)     2.399k ± 14%     +63.49% (p=0.000 n=8)     1.592k ± 13%           ~ (p=0.065 n=8)
WidenCall/gray8-gray16/32            188.6 ± 18%     4510.9 ±  8%   +2291.57% (p=0.000 n=8)     4523.9 ±  7%   +2298.47% (p=0.000 n=8)     4868.4 ± 10%   +2481.13% (p=0.000 n=8)
WidenCall/gray8-gray16/64            194.6 ± 16%     8131.3 ±  7%   +4078.34% (p=0.000 n=8)     7777.1 ±  8%   +3896.36% (p=0.000 n=8)     9018.6 ±  5%   +4534.30% (p=0.000 n=8)
WidenCall/gray8-gray16/1000          192.7 ± 17%    27249.4 ±  7%  +14044.16% (p=0.000 n=8)    26878.7 ±  8%  +13851.74% (p=0.000 n=8)    39025.1 ± 13%  +20156.47% (p=0.000 n=8)
WidenCall/rgb8-rgb16/16              48.53 ± 21%    1979.80 ± 18%   +3979.13% (p=0.000 n=8)    2093.32 ±  9%   +4213.00% (p=0.000 n=8)    2174.55 ±  7%   +4380.36% (p=0.000 n=8)
WidenCall/rgb8-rgb16/166             64.00 ± 26%    7812.97 ± 43%  +12108.72% (p=0.000 n=8)    7037.58 ±  5%  +10897.08% (p=0.000 n=8)   10520.67 ± 10%  +16339.83% (p=0.000 n=8)
WidenCall/rgb8-rgb16/1000            63.82 ± 20%   10356.81 ±  7%  +16129.43% (p=0.000 n=8)   10631.89 ±  8%  +16560.48% (p=0.000 n=8)   15757.03 ±  8%  +24591.74% (p=0.000 n=8)
WidenCall/rgba8-rgba16/4             383.5 ± 22%      404.7 ±  9%      +5.54% (p=0.005 n=8)      621.5 ±  7%     +62.07% (p=0.000 n=8)      417.9 ± 16%      +8.98% (p=0.007 n=8)
WidenCall/rgba8-rgba16/8             46.53 ± 15%    1100.65 ±  4%   +2265.47% (p=0.000 n=8)    1118.70 ±  6%   +2304.27% (p=0.000 n=8)    1239.79 ±  8%   +2564.50% (p=0.000 n=8)
WidenCall/rgba8-rgba16/16            47.39 ± 17%    2040.23 ±  6%   +4205.19% (p=0.000 n=8)    1944.17 ±  7%   +4002.49% (p=0.000 n=8)    2266.48 ±  8%   +4682.60% (p=0.000 n=8)
WidenCall/rgba8-rgba16/22            43.73 ± 14%    2439.37 ± 22%   +5477.62% (p=0.000 n=8)    2409.93 ±  7%   +5410.29% (p=0.000 n=8)    2782.94 ±  7%   +6263.19% (p=0.000 n=8)
WidenCall/rgba8-rgba16/64            47.81 ± 14%    4706.06 ± 12%   +9743.25% (p=0.000 n=8)    4156.36 ± 28%   +8593.51% (p=0.000 n=8)    5933.85 ± 22%  +12311.33% (p=0.000 n=8)
WidenCall/rgba8-rgba16/166           45.44 ± 14%    6301.67 ± 33%  +13769.64% (p=0.000 n=8)    5998.73 ± 10%  +13102.88% (p=0.000 n=8)    8721.35 ± 12%  +19095.23% (p=0.000 n=8)
WidenCall/rgba8-rgba16/256           47.81 ± 12%    6940.76 ± 10%  +14415.85% (p=0.000 n=8)    6631.52 ±  7%  +13769.11% (p=0.000 n=8)    9774.35 ± 16%  +20342.02% (p=0.000 n=8)
WidenCall/rgba8-rgba16/1000          47.82 ± 13%    7907.00 ±  6%  +16434.92% (p=0.000 n=8)    7614.79 ±  7%  +15823.86% (p=0.000 n=8)   12036.10 ±  7%  +25069.59% (p=0.000 n=8)
WidenCall/rgba8-rgba16/8192          48.08 ±  9%    5236.57 ±  1%  +10792.51% (p=0.000 n=8)    6639.66 ±  7%  +13711.06% (p=0.000 n=8)    6741.78 ±  2%  +13923.46% (p=0.000 n=8)
WidenImage/gray8-gray16/16x16       1.738k ± 23%     1.839k ± 14%      +5.80% (p=0.007 n=8)     3.703k ±  8%    +113.06% (p=0.000 n=8)     1.833k ± 15%      +5.50% (p=0.050 n=8)
WidenImage/rgb8-rgb16/16x16          47.75 ± 19%    2388.75 ±  4%   +4902.09% (p=0.000 n=8)    2891.30 ± 15%   +5954.43% (p=0.000 n=8)    2625.02 ± 11%   +5396.85% (p=0.000 n=8)
WidenImage/rgba8-rgba16/16x16        47.61 ±  9%    2726.44 ± 10%   +5626.61% (p=0.000 n=8)    2598.07 ±  6%   +5356.98% (p=0.000 n=8)    3257.35 ± 11%   +6741.72% (p=0.000 n=8)
WidenImage/rgba8-rgba16/32x32        47.20 ± 11%    4121.27 ±  6%   +8630.59% (p=0.000 n=8)    3709.40 ±  4%   +7758.07% (p=0.000 n=8)    4993.92 ± 23%  +10479.22% (p=0.000 n=8)
WidenImage/rgba8-rgba16/64x64        48.53 ± 17%    5638.66 ±  3%  +11517.73% (p=0.000 n=8)    4882.84 ± 21%   +9960.44% (p=0.000 n=8)    7246.84 ±  5%  +14831.17% (p=0.000 n=8)
WidenImage/rgba8-rgba16/1200x1200    43.22 ± 12%    2233.51 ±  7%   +5067.76% (p=0.000 n=8)    2272.02 ±  9%   +5156.87% (p=0.000 n=8)    2290.16 ± 12%   +5198.84% (p=0.000 n=8)
WidenImage/rgba8-rgba16/4096x3072    44.84 ± 15%     789.56 ± 28%   +1661.02% (p=0.000 n=8)     854.39 ± 20%   +1805.63% (p=0.000 n=8)     862.99 ± 26%   +1824.81% (p=0.000 n=8)
Control/rgba8-bgra8/1000            30.61k ±  5%     30.49k ±  1%           ~ (p=0.959 n=8)     30.40k ± 10%           ~ (p=0.382 n=8)     30.52k ±  4%           ~ (p=0.798 n=8)
Control/rgba16-rgba8/1000           11.50k ±  2%     11.39k ±  2%      -0.92% (p=0.015 n=8)     11.30k ±  5%      -1.75% (p=0.007 n=8)     11.47k ±  1%           ~ (p=0.442 n=8)
geomean                              132.4           3.943k         +2877.50%                   4.173k         +3051.26%                   4.662k         +3420.20%
```

### baseline

```text
                                  │    before    │                tobytes32                 │                 shuf16                 │                  after                   │
                                  │     MP/s     │      MP/s       vs base                  │     MP/s       vs base                 │      MP/s       vs base                  │
WidenCall/gray8-gray16/16           1.377k ±  2%     1.510k ± 30%           ~ (p=0.105 n=8)    2.142k ± 34%    +55.51% (p=0.000 n=8)     1.515k ± 10%      +9.98% (p=0.003 n=8)
WidenCall/gray8-gray16/32            191.6 ±  3%     4554.5 ±  5%   +2276.83% (p=0.000 n=8)    3809.5 ±  1%  +1888.06% (p=0.000 n=8)     4582.8 ±  3%   +2291.62% (p=0.000 n=8)
WidenCall/gray8-gray16/64            194.1 ± 23%     8042.6 ±  5%   +4043.52% (p=0.000 n=8)    6301.3 ±  2%  +3146.42% (p=0.000 n=8)     8051.6 ±  1%   +4048.15% (p=0.000 n=8)
WidenCall/gray8-gray16/1000          193.0 ±  4%    27311.1 ± 16%  +14054.12% (p=0.000 n=8)   15827.2 ±  1%  +8102.53% (p=0.000 n=8)    27206.6 ±  7%  +13999.96% (p=0.000 n=8)
WidenCall/rgb8-rgb16/16              48.72 ±  6%    1943.92 ± 32%   +3890.39% (p=0.000 n=8)   1727.95 ±  2%  +3447.06% (p=0.000 n=8)    1969.05 ±  1%   +3941.98% (p=0.000 n=8)
WidenCall/rgb8-rgb16/166             63.70 ±  6%    7823.59 ±  2%  +12181.93% (p=0.000 n=8)   4731.95 ±  1%  +7328.49% (p=0.000 n=8)    7823.15 ±  7%  +12181.24% (p=0.000 n=8)
WidenCall/rgb8-rgb16/1000            65.69 ±  3%   10246.16 ±  7%  +15498.93% (p=0.000 n=8)   5679.77 ±  7%  +8546.98% (p=0.000 n=8)   10316.06 ±  2%  +15605.34% (p=0.000 n=8)
WidenCall/rgba8-rgba16/4             336.8 ± 10%      377.3 ± 21%     +12.03% (p=0.010 n=8)     536.0 ±  1%    +59.15% (p=0.000 n=8)      377.5 ±  7%     +12.08% (p=0.000 n=8)
WidenCall/rgba8-rgba16/8             47.77 ±  8%    1142.06 ±  7%   +2290.50% (p=0.000 n=8)    942.91 ± 12%  +1873.66% (p=0.000 n=8)    1142.80 ±  1%   +2292.05% (p=0.000 n=8)
WidenCall/rgba8-rgba16/16            48.65 ±  4%    2006.95 ±  8%   +4025.29% (p=0.000 n=8)   1567.20 ±  1%  +3121.38% (p=0.000 n=8)    2009.16 ±  9%   +4029.83% (p=0.000 n=8)
WidenCall/rgba8-rgba16/22            44.79 ±  3%    2377.70 ± 10%   +5208.55% (p=0.000 n=8)   1916.72 ±  2%  +4179.36% (p=0.000 n=8)    2413.32 ±  3%   +5288.08% (p=0.000 n=8)
WidenCall/rgba8-rgba16/64            49.09 ±  4%    4665.84 ± 10%   +9403.70% (p=0.000 n=8)   3019.08 ±  2%  +6049.47% (p=0.000 n=8)    4685.20 ±  4%   +9443.13% (p=0.000 n=8)
WidenCall/rgba8-rgba16/166           48.86 ±  3%    6340.88 ±  7%  +12878.97% (p=0.000 n=8)   3759.62 ±  3%  +7595.48% (p=0.000 n=8)    6376.80 ±  2%  +12952.49% (p=0.000 n=8)
WidenCall/rgba8-rgba16/256           49.35 ±  3%    6982.97 ± 10%  +14049.88% (p=0.000 n=8)   3957.51 ±  5%  +7919.26% (p=0.000 n=8)    6971.05 ±  5%  +14025.72% (p=0.000 n=8)
WidenCall/rgba8-rgba16/1000          49.44 ±  4%    7854.81 ±  1%  +15787.56% (p=0.000 n=8)   4188.77 ±  5%  +8372.42% (p=0.000 n=8)    7889.91 ±  5%  +15858.56% (p=0.000 n=8)
WidenCall/rgba8-rgba16/8192          48.17 ±  3%    6496.45 ±  3%  +13385.12% (p=0.000 n=8)   4461.90 ± 29%  +9161.85% (p=0.000 n=8)    6510.54 ± 14%  +13414.35% (p=0.000 n=8)
WidenImage/gray8-gray16/16x16       1.592k ±  5%     1.757k ±  5%     +10.38% (p=0.000 n=8)    3.526k ±  1%   +121.48% (p=0.000 n=8)     1.758k ±  5%     +10.45% (p=0.000 n=8)
WidenImage/rgb8-rgb16/16x16          48.86 ±  3%    2335.42 ± 13%   +4679.82% (p=0.000 n=8)   2499.89 ±  6%  +5016.43% (p=0.000 n=8)    2315.72 ±  3%   +4639.51% (p=0.000 n=8)
WidenImage/rgba8-rgba16/16x16        48.84 ±  5%    2800.58 ±  1%   +5633.61% (p=0.000 n=8)   2111.68 ±  4%  +4223.24% (p=0.000 n=8)    2803.18 ±  4%   +5638.92% (p=0.000 n=8)
WidenImage/rgba8-rgba16/32x32        49.19 ±  6%    4129.54 ±  5%   +8295.08% (p=0.000 n=8)   2890.70 ±  5%  +5776.59% (p=0.000 n=8)    4137.01 ±  6%   +8310.26% (p=0.000 n=8)
WidenImage/rgba8-rgba16/64x64        48.70 ±  4%    5490.20 ± 16%  +11174.67% (p=0.000 n=8)   3504.27 ±  4%  +7096.37% (p=0.000 n=8)    5463.49 ± 13%  +11119.81% (p=0.000 n=8)
WidenImage/rgba8-rgba16/1200x1200    45.99 ±  4%    2446.36 ±  7%   +5219.34% (p=0.000 n=8)   2427.20 ±  6%  +5177.68% (p=0.000 n=8)    2411.50 ± 11%   +5143.53% (p=0.000 n=8)
WidenImage/rgba8-rgba16/4096x3072    45.87 ±  4%    1037.05 ±  5%   +2160.85% (p=0.000 n=8)   1028.55 ±  7%  +2142.30% (p=0.000 n=8)    1030.25 ±  5%   +2146.02% (p=0.000 n=8)
Control/rgba8-bgra8/1000            3.762k ± 11%     3.758k ±  2%           ~ (p=0.878 n=8)    3.750k ±  9%          ~ (p=0.721 n=8)     3.762k ± 26%           ~ (p=0.645 n=8)
Control/rgba16-rgba8/1000           6.116k ±  1%     6.102k ±  1%           ~ (p=0.645 n=8)    6.130k ±  0%          ~ (p=0.279 n=8)     6.100k ±  1%           ~ (p=0.574 n=8)
geomean                              119.6           3.594k         +2904.47%                  2.942k        +2359.84%                   3.598k         +2907.79%
```
