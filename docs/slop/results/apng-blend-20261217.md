# APNG `Out.blend`: skip transparent source writeback

`Out.blend` in `src/png/Decoder.zig` composites a `.src_over` span in straight
16-bit RGBA and previously wrote every pixel back to the destination canvas,
even when the source pixel had alpha 0 (`s[k][3] == 0`). For destination
formats where converting to `rgba16` and back is not the identity
(`rgba8_premul`, `bgra8_premul`, `gray_alpha8_premul`, `rgba16_premul`,
`bgra16_premul`, `gray_alpha16_premul`, and `gray_f32`), transparent source
pixels mutated existing destination pixels.

The fix guards the writeback loop with `if (s[k][3] != 0)`.

## Method

Machine: Intel Xeon Processor @ 2.60 GHz (4 vCPUs, AVX-512, Linux 6.1), Zig
0.17.1. Both binaries compile the standalone harness
against all five modules (`root`, `image`,
`compress`, `fastmem`, `fastmem_options`) with `-OReleaseFast -mcpu=native`
repeated before every `-M` flag (because `zig build-exe` resets per-module
settings after each `-M`):

- **Arm A (base):** `54c6c472` (`src/png/Decoder.zig` extracted from git).
- **Arm B (patched):** working tree `src/png/Decoder.zig` with the
  `if (s[k][3] != 0)` writeback guard.
- **A/A control (`AA1`, `AA2`):** two copies of the Arm A binary run under the
  same alternating schedule to measure this shared host's drift floor.

Each case synthesizes a deterministic multi-frame RGBA8 APNG via
`image.png.encodeAnimation` (`effort = .fast`, `reduce = false`,
`filter = .none`) with frame 0 using `.src` and frames `1..N-1` using
`.src_over`, across four sizes and fixed iteration counts:

- `16x16` (4 frames, 3,000 fixed iterations per sample),
- `128x128` (4 frames, 100 fixed iterations per sample),
- `512x512` (3 frames, 10 fixed iterations per sample),
- `1920x1080` (2 frames, 5 fixed iterations per sample).

Alpha patterns on blended frames are `clear` (100% alpha 0), `sparse` (90%
alpha 0, 5% alpha 128, 5% alpha 255), `mixed` (25% alpha 0, 50%
semi-transparent, 25% alpha 255), and `opaque` (100% alpha 255, with frame 0
pixel 0 at alpha 128 so `pixelAlpha()` stays true). Each sample warms up
`max(2, iters / 10)` iterations, runs the fixed iteration count, and asserts
that the final-canvas FNV-1a checksum matches warmup. Runs are pinned to core 3
(`taskset -c 3`) for 12 interleaved rounds (`n = 12`) with alternating arm
order (`A, B` on odd rounds; `B, A` on even rounds).

## Checksums

`bench --check` records each case's final-canvas FNV-1a checksum and counts
destination pixels mutated on any blended frame where the source pixel had
alpha 0 (`checksums-A.txt`, `checksums-B.txt`):

- All 14 `rgba8` and `opaque` cases produce bit-identical checksums between
  Arm A and Arm B (`sa0_mutated = 0` in both).
- All 6 premultiplied and `gray_f32` cases with transparent source pixels
  mutate destination pixels in Arm A (`16x16_sparse_rgba8_premul`: 370;
  `128x128_sparse_rgba8_premul`: 19,773; `128x128_mixed_rgba8_premul`: 2,478;
  `512x512_sparse_rgba8_premul`: 244,130; `512x512_mixed_rgba16_premul`:
  63,989; `512x512_mixed_gray_f32`: 130,712) and have `sa0_mutated = 0` in
  Arm B, so their checksums intentionally differ.
- `AA1` and `AA2` produce identical checksums across all 20 cases.

## Results (A/B and A/A control)

`benchstat` on MP/s (`ab-benchstat.txt` and `aa-benchstat.txt`, `n = 12`):

| case                          |  A (MP/s) |  B (MP/s) | A/B vs base | A/B p | A/A vs base | A/A p |
| ----------------------------- | --------: | --------: | ----------: | ----: | ----------: | ----: |
| `16x16_sparse_rgba8`          |     23.58 |     24.88 |      +5.51% | 0.017 |           ~ | 0.580 |
| `16x16_sparse_rgba8_premul`   |     30.27 |     31.95 |      +5.57% | 0.006 |           ~ | 0.131 |
| `16x16_mixed_rgba8`           |     22.21 |     22.89 |           ~ | 0.098 |           ~ | 0.514 |
| `16x16_opaque_rgba8`          |     24.32 |     24.12 |           ~ | 0.966 |           ~ | 0.418 |
| `128x128_clear_rgba8`         |     26.22 |     27.59 |      +5.21% | 0.037 |           ~ | 0.843 |
| `128x128_sparse_rgba8`        |     25.59 |     26.85 |           ~ | 0.068 |           ~ | 0.601 |
| `128x128_sparse_rgba8_premul` |     34.30 |     36.42 |      +6.18% | 0.050 |           ~ | 0.788 |
| `128x128_mixed_rgba8`         |     24.21 |     24.50 |           ~ | 0.183 |           ~ | 0.944 |
| `128x128_mixed_rgba8_premul`  |     31.50 |     31.80 |           ~ | 0.213 |           ~ | 0.579 |
| `128x128_opaque_rgba8`        |     26.23 |     26.48 |           ~ | 0.551 |           ~ | 0.723 |
| `512x512_clear_rgba8`         |     29.12 |     30.26 |      +3.92% | 0.020 |           ~ | 0.434 |
| `512x512_sparse_rgba8`        |     28.66 |     29.98 |      +4.64% | 0.003 |           ~ | 0.921 |
| `512x512_sparse_rgba8_premul` |     38.46 |     40.24 |      +4.63% | 0.010 |           ~ | 0.977 |
| `512x512_mixed_rgba8`         |     26.80 |     27.43 |           ~ | 0.068 |           ~ | 0.660 |
| `512x512_mixed_rgba16_premul` |     34.00 |     33.89 |           ~ | 0.887 |           ~ | 0.887 |
| `512x512_mixed_gray_f32`      |     36.13 |     36.30 |           ~ | 0.514 |           ~ | 0.854 |
| `512x512_opaque_rgba8`        |     28.89 |     29.28 |           ~ | 0.326 |           ~ | 0.943 |
| `1920x1080_sparse_rgba8`      |     37.30 |     39.13 |           ~ | 0.052 |           ~ | 0.755 |
| `1920x1080_mixed_rgba8`       |     35.38 |     35.44 |           ~ | 0.944 |           ~ | 0.755 |
| `1920x1080_opaque_rgba8`      |     38.03 |     38.29 |           ~ | 0.713 |           ~ | 0.755 |
| **geomean**                   | **29.63** | **30.45** |  **+2.75%** |     - |  **+3.99%** |     - |

Per-round geomean MP/s ratios (`paired.txt`):

- **A/B (`B / A`):** range `0.8166×` to `1.2524×`, median `1.0597×` (geomean of
  per-case paired medians `1.0576×`).
- **A/A (`AA2 / AA1`):** range `0.8387×` to `1.1892×`, median `1.0398×`
  (geomean of per-case paired medians `1.0367×`).

## Interpretation

- **Treat this change as a correctness fix with no measurable regression, not a
  speedup claim.** On this shared cloud host, identical binaries (A/A) show a
  `+3.99%` MP/s (`−3.69%` sec/op) `benchstat` geomean shift with `±15–20%`
  pass-to-pass swings (0/20 rows at `p ≤ 0.05`). The A/B geomean (`+2.75%`
  MP/s, `−2.68%` sec/op) sits inside that host noise floor.
- The only 7 rows reaching `p ≤ 0.05` in A/B are `clear` and `sparse` cases
  (90–100% transparent source pixels, `+3.92%` to `+6.18%`), consistent with
  skipping most row stores. Every `mixed` (25% transparent) and `opaque` (0%
  transparent) row, including 16×16 icons, shows no statistically significant
  difference (`~`, `p = 0.068–0.966`, 0 slower rows).

Memory: `Config.work_len` is unchanged. The guard uses the existing source span.

Raw files: `apng-blend-20261217/` (`env.txt`,
`checksums-A.txt`, `checksums-B.txt`, `ab-A.txt`, `ab-B.txt`,
`ab-benchstat.txt`, `aa-1.txt`, `aa-2.txt`, `aa-benchstat.txt`, `paired.txt`).
