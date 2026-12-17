# image.resize sRGB and empty-image contract fixes, 2026-12-17

Interleaved A/B measurement checking hot-path throughput for the final
`src/resize.zig` sRGB cross-format, alpha, NaN/subnormal, and empty-image fixes
(`sha256: 379a88a4467b9528994a975ada636017569b701d9c18b27423f7bbc8b804fea0`,
including `Layout.srgb` and the `std.math.isInf(scale)` subnormal-alpha
division fallback) against base commit `54c6c472`. Only tests and comments
changed in that file after measurement.

The first fix candidate added an `if (r.encode_srgb and color) srgbEncode(...)`
branch to `Resizer.packRow`'s `.f32` arm and regressed float resizes by 10.2%
to 13.5% (162.2 → 145.6 MP/s and 18.79 → 16.25 MP/s). Routing `srgb` float and
premultiplication changes through `packFormat` instead leaves `packRow`'s
`.f32` arm untouched and eliminates the regression: across 25 interleaved
rounds on all six workloads (including straight-alpha `rgba_f32` through
`unpremultiply`, premultiplied `rgba_f32_premul`, 8-bit sRGB thumbnails, and
64×64 icons), every row is statistically indistinguishable from base
(`p >= 0.488`, geomean 259.2 → 258.9 MP/s, -0.14%).

Those rows measure unchanged conversions. When sRGB filtering now needs a
conversion to float or a change in alpha association, `workLen` can grow
by one destination-width row in the source format, rounded up to 64 bytes.
At 1920×1080 → 640×360 with the default filter and `.srgb`, measured
`workLen` for `rgba_f32` or `rgba8_premul` output grew from 383103 bytes
to 385663 with `rgba8` input or 388223 with `rgba16` input. For `rgba8`
output both stayed at 383103. The extra row lets the ordinary converter
change alpha association in encoded space.

## Method

- CPU: Intel(R) Xeon(R) Processor @ 2.60GHz, 4 threads, pinned to core 3 with
  `taskset -c 3`.
- Compiler and flags: Zig 0.17.1, `zig build-exe -OReleaseFast -mcpu=native`.
- Arms: `base` built from `src/resize.zig` at `54c6c472`; `after` built from
  the final `src/resize.zig`
  (`sha256: 379a88a4467b9528994a975ada636017569b701d9c18b27423f7bbc8b804fea0`).
- Protocol: 25 interleaved rounds alternating execution order (`base` then
  `after` on odd rounds, `after` then `base` on even rounds), with a 10%
  warmup before timing each case. Compared with `benchstat`.
- Throughput: source megapixels per second (`src_width * src_height / 1e6 / sec_per_op`).
- Cases:
  - `ResizeRGB8Srgb1000to256`: `rgb8`, 1000×750 → 256×192, `colorspace = .srgb`, 60 iters/sample.
  - `ResizeRGBAF32Half512`: `rgba_f32` (straight alpha, hits `unpremultiply` + `isInf(scale)`), 512×512 → 256×256, `colorspace = .linear`, 60 iters/sample.
  - `ResizeRGBAF32PremulHalf512`: `rgba_f32_premul`, 512×512 → 256×256, `colorspace = .linear`, 60 iters/sample.
  - `ResizeRGBAF32Double128`: `rgba_f32` (straight alpha), 128×128 → 256×256, `colorspace = .srgb`, 120 iters/sample.
  - `ResizeGray8Quarter64`: `gray8`, 64×64 → 16×16, `colorspace = .linear`, 10,000 iters/sample.
  - `ResizeBGRA8PremulQuarter64`: `bgra8_premul`, 64×64 → 16×16, `colorspace = .linear`, 6,000 iters/sample.

## Final fix (`packFormat` routing, `Layout.srgb`, `isInf(scale)` fallback)

| Case                       | base MP/s | after MP/s | vs base |     p |
| -------------------------- | --------: | ---------: | ------: | ----: |
| ResizeRGB8Srgb1000to256    |     301.8 |      299.8 |       ~ | 0.733 |
| ResizeRGBAF32Half512       |     179.7 |      179.1 |       ~ | 0.488 |
| ResizeRGBAF32PremulHalf512 |     220.1 |      218.1 |       ~ | 0.497 |
| ResizeRGBAF32Double128     |     21.64 |      21.59 |       ~ | 0.733 |
| ResizeGray8Quarter64       |      1339 |       1351 |       ~ | 0.577 |
| ResizeBGRA8PremulQuarter64 |     877.0 |      880.5 |       ~ | 0.985 |
| geomean                    |     259.2 |      258.9 |  -0.14% |       |

Raw `benchstat` output (`n=25`):

```text
                           │    base     │               after                │
                           │   sec/op    │   sec/op     vs base               │
ResizeRGB8Srgb1000to256      2.485m ± 4%   2.502m ± 1%       ~ (p=0.729 n=25)
ResizeRGBAF32Half512         1.459m ± 3%   1.464m ± 3%       ~ (p=0.488 n=25)
ResizeRGBAF32PremulHalf512   1.191m ± 3%   1.202m ± 3%       ~ (p=0.500 n=25)
ResizeRGBAF32Double128       757.0µ ± 3%   758.8µ ± 1%       ~ (p=0.744 n=25)
ResizeGray8Quarter64         3.058µ ± 2%   3.031µ ± 2%       ~ (p=0.577 n=25)
ResizeBGRA8PremulQuarter64   4.670µ ± 3%   4.652µ ± 4%       ~ (p=0.985 n=25)
geomean                      189.8µ        190.0µ       +0.14%

                           │    base     │               after                │
                           │    MP/s     │    MP/s      vs base               │
ResizeRGB8Srgb1000to256       301.8 ± 4%    299.8 ± 1%       ~ (p=0.733 n=25)
ResizeRGBAF32Half512          179.7 ± 3%    179.1 ± 3%       ~ (p=0.488 n=25)
ResizeRGBAF32PremulHalf512    220.1 ± 3%    218.1 ± 4%       ~ (p=0.497 n=25)
ResizeRGBAF32Double128        21.64 ± 3%    21.59 ± 2%       ~ (p=0.733 n=25)
ResizeGray8Quarter64         1.339k ± 2%   1.351k ± 2%       ~ (p=0.577 n=25)
ResizeBGRA8PremulQuarter64    877.0 ± 3%    880.5 ± 4%       ~ (p=0.985 n=25)
geomean                       259.2         258.9       -0.14%
```

## Reproducing

Run inside `nix develop` from the repository root with a worktree of base
commit `54c6c472` (e.g. `git worktree add /tmp/base 54c6c472`) and the
benchmark driver below saved to `/tmp/ab_bench.zig`:

```bash
zig build-exe -OReleaseFast -mcpu=native -femit-bin=/tmp/ab_base \
  --dep resize -Mroot=/tmp/ab_bench.zig -Mresize=/tmp/base/src/resize.zig
zig build-exe -OReleaseFast -mcpu=native -femit-bin=/tmp/ab_after \
  --dep resize -Mroot=/tmp/ab_bench.zig -Mresize=src/resize.zig

core=$(( $(nproc) - 1 ))
: > /tmp/ab_base.txt
: > /tmp/ab_after.txt
for round in $(seq 1 25); do
  if (( round % 2 == 1 )); then
    taskset -c "$core" /tmp/ab_base >> /tmp/ab_base.txt
    taskset -c "$core" /tmp/ab_after >> /tmp/ab_after.txt
  else
    taskset -c "$core" /tmp/ab_after >> /tmp/ab_after.txt
    taskset -c "$core" /tmp/ab_base >> /tmp/ab_base.txt
  fi
done
benchstat base=/tmp/ab_base.txt after=/tmp/ab_after.txt
```

Benchmark driver (`/tmp/ab_bench.zig`):

```zig
const std = @import("std");
const resize_mod = @import("resize");

const orient_params = @typeInfo(@TypeOf(resize_mod.orient)).@"fn".param_types;
const PixelBuffer = orient_params[0].?;
const PixelFormat = @FieldType(PixelBuffer, "format");
const Options = resize_mod.Options;

const Case = struct {
    name: []const u8,
    fmt: PixelFormat,
    sw: u32,
    sh: u32,
    dw: u32,
    dh: u32,
    opt: Options,
    iters: usize,
};

const cases = [_]Case{
    .{ .name = "ResizeRGB8Srgb1000to256", .fmt = .rgb8, .sw = 1000, .sh = 750, .dw = 256, .dh = 192, .opt = .{ .colorspace = .srgb }, .iters = 60 },
    .{ .name = "ResizeRGBAF32Half512", .fmt = .rgba_f32, .sw = 512, .sh = 512, .dw = 256, .dh = 256, .opt = .{ .colorspace = .linear }, .iters = 60 },
    .{ .name = "ResizeRGBAF32PremulHalf512", .fmt = .rgba_f32_premul, .sw = 512, .sh = 512, .dw = 256, .dh = 256, .opt = .{ .colorspace = .linear }, .iters = 60 },
    .{ .name = "ResizeRGBAF32Double128", .fmt = .rgba_f32, .sw = 128, .sh = 128, .dw = 256, .dh = 256, .opt = .{ .colorspace = .srgb }, .iters = 120 },
    .{ .name = "ResizeGray8Quarter64", .fmt = .gray8, .sw = 64, .sh = 64, .dw = 16, .dh = 16, .opt = .{ .colorspace = .linear }, .iters = 10000 },
    .{ .name = "ResizeBGRA8PremulQuarter64", .fmt = .bgra8_premul, .sw = 64, .sh = 64, .dw = 16, .dh = 16, .opt = .{ .colorspace = .linear }, .iters = 6000 },
};

fn nowNs() i128 {
    var ts: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i128, ts.sec) * 1_000_000_000 + ts.nsec;
}

pub fn main() !void {
    const alloc = std.heap.page_allocator;
    var sink: u64 = 0;
    var buf: [4096]u8 = undefined;

    for (cases) |c| {
        const bpp = c.fmt.bytesPerPixel();
        const src_mem = try alloc.alloc(u8, c.sw * c.sh * bpp);
        defer alloc.free(src_mem);
        for (src_mem, 0..) |*b, i| b.* = @truncate(i *% 37 +% 11);
        if (c.fmt.sample() == .f32) {
            const flts = std.mem.bytesAsSlice(f32, @as([]align(4) u8, @alignCast(src_mem)));
            for (flts, 0..) |*v, i| v.* = @as(f32, @floatFromInt(i % 256)) / 255.0;
        }
        const dst_mem = try alloc.alloc(u8, c.dw * c.dh * bpp);
        defer alloc.free(dst_mem);
        const wl = resize_mod.workLen(c.fmt, c.dw, c.dh, c.fmt, c.sw, c.sh, c.opt).?;
        const work = try alloc.alloc(u8, wl);
        defer alloc.free(work);
        const src = try PixelBuffer.init(src_mem, c.fmt, c.sw, c.sh);
        const dst = try PixelBuffer.init(dst_mem, c.fmt, c.dw, c.dh);

        for (0..@max(1, c.iters / 10)) |_| {
            try resize_mod.resize(dst, src, work, c.opt);
            sink +%= dst_mem[0];
        }

        const t0 = nowNs();
        for (0..c.iters) |_| {
            try resize_mod.resize(dst, src, work, c.opt);
            sink +%= dst_mem[0];
        }
        const t1 = nowNs();
        const elapsed_ns: f64 = @floatFromInt(t1 - t0);
        const ns_per_op = elapsed_ns / @as(f64, @floatFromInt(c.iters));
        const src_mpx = @as(f64, @floatFromInt(@as(u64, c.sw) * c.sh)) / 1e6;
        const mpx_per_sec = src_mpx / (ns_per_op / 1e9);

        const line = try std.fmt.bufPrint(&buf, "Benchmark{s}\t{d}\t{d:.1} ns/op\t{d:.2} MP/s\n", .{
            c.name, c.iters, ns_per_op, mpx_per_sec,
        });
        _ = std.os.linux.write(1, line.ptr, line.len);
    }
    std.mem.doNotOptimizeAway(&sink);
}
```

## Rejected candidate (`srgbEncode` branch in `packRow`'s `.f32` arm)

Adding `if (r.encode_srgb and color) srgbEncode(...)` inside `packRow`'s scalar
`.f32` loop degraded codegen for `.f32 -> .f32` resizes (even when
`encode_srgb` was false) and was discarded in favor of `packFormat` routing.

Raw `benchstat` output (`n=15`):

```text
                           │     base     │                after                 │
                           │    sec/op    │    sec/op     vs base                │
ResizeRGB8Srgb1000to256      2.760m ±  5%    2.637m ± 3%        ~ (p=0.148 n=15)
ResizeRGBAF32Half512         1.617m ± 10%    1.801m ± 5%  +11.40% (p=0.001 n=15)
ResizeRGBAF32Double128       871.8µ ±  6%   1008.1µ ± 6%  +15.64% (p=0.000 n=15)
ResizeGray8Quarter64         3.264µ ±  7%    3.279µ ± 8%        ~ (p=0.512 n=15)
ResizeBGRA8PremulQuarter64   4.891µ ±  4%    5.152µ ± 6%        ~ (p=0.098 n=15)
geomean                      144.1µ          151.9µ        +5.43%

                           │    base     │                after                │
                           │    MP/s     │    MP/s      vs base                │
ResizeRGB8Srgb1000to256       271.8 ± 5%    284.4 ± 3%        ~ (p=0.148 n=15)
ResizeRGBAF32Half512          162.2 ± 9%    145.6 ± 5%  -10.24% (p=0.001 n=15)
ResizeRGBAF32Double128        18.79 ± 6%    16.25 ± 6%  -13.52% (p=0.000 n=15)
ResizeGray8Quarter64         1.255k ± 6%   1.249k ± 7%        ~ (p=0.512 n=15)
ResizeBGRA8PremulQuarter64    837.4 ± 4%    795.1 ± 6%        ~ (p=0.098 n=15)
geomean                       244.3         231.7        -5.14%
```
