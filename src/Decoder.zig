//! A decoder for any format this build supports: `initDetect` picks the
//! format from the input's first bytes, and the calls are the same as each
//! format's own `Decoder`. Each format module with a `Decoder` is all this
//! needs.

const std = @import("std");
const print = std.debug.print;
const Io = std.Io;
const testing = std.testing;

const bmp_mod = @import("bmp/root.zig");
const decode = @import("decode.zig");
const detect = @import("detect.zig");
const Format = detect.Format;
const gif_mod = @import("gif/root.zig");
const ico_mod = @import("ico/root.zig");
const jpeg_mod = @import("jpeg/root.zig");
const jxl_mod = @import("jxl/root.zig");
const netpbm_mod = @import("netpbm/root.zig");
const pixel = @import("pixel.zig");
const PixelBuffer = pixel.PixelBuffer;
const PixelFormat = pixel.PixelFormat;
const png_mod = @import("png/root.zig");
const qoi_mod = @import("qoi/root.zig");
const tga_mod = @import("tga/root.zig");
const tiff_mod = @import("tiff/root.zig");
const wbmp_mod = @import("wbmp/root.zig");
const webp_mod = @import("webp/root.zig");

const Decoder = @This();

/// Every supported format's errors, and `UnknownFormat` for input that
/// matches none.
pub const Error = blk: {
    var E = decode.Error || error{UnknownFormat};
    for (std.enums.values(Format)) |f| {
        if (supports(f)) E = E || Impl(f).Error;
    }
    break :blk E;
};

impl: Union,
/// The frames `decodeFrame` has returned, and whether it has returned null.
frames: u32,
done: bool,

/// One field per format; a format without a decoder in this build holds
/// `Missing` and is never active.
const Union = union(Format) {
    png: Impl(.png),
    jpeg: Impl(.jpeg),
    gif: Impl(.gif),
    webp: Impl(.webp),
    tiff: Impl(.tiff),
    jxl: Impl(.jxl),
    bmp: Impl(.bmp),
    ico: Impl(.ico),
    cur: Impl(.cur),
    tga: Impl(.tga),
    netpbm: Impl(.netpbm),
    wbmp: Impl(.wbmp),
    qoi: Impl(.qoi),
};

fn ModuleFor(f: Format) type {
    return switch (f) {
        .png => png_mod,
        .jpeg => jpeg_mod,
        .gif => gif_mod,
        .webp => webp_mod,
        .tiff => tiff_mod,
        .jxl => jxl_mod,
        .bmp => bmp_mod,
        .ico, .cur => ico_mod,
        .tga => tga_mod,
        .netpbm => netpbm_mod,
        .wbmp => wbmp_mod,
        .qoi => qoi_mod,
    };
}

/// Whether this build decodes `format`.
pub fn supports(f: Format) bool {
    switch (f) {
        inline else => |tag| return comptime @hasDecl(ModuleFor(tag), "Decoder"),
    }
}

fn Impl(comptime f: Format) type {
    return if (supports(f)) ModuleFor(f).Decoder else Missing;
}

const Missing = struct {
    const Error = error{};
    fn decodeConfig(_: *Missing) error{}!decode.Config {
        unreachable;
    }
    fn decodeFrame(_: *Missing, _: PixelBuffer, _: []u8) error{}!?decode.Frame {
        unreachable;
    }
};

/// A decoder for `format` on `reader`, whose buffer must hold at least
/// `image.min_buffer_len` bytes.
pub fn init(f: Format, reader: *Io.Reader, options: decode.Options) error{Unsupported}!Decoder {
    switch (f) {
        inline else => |tag| {
            if (comptime !supports(tag)) return error.Unsupported;
            const D = Impl(tag);
            var o: D.Options = .{};
            inline for (@typeInfo(decode.Options).@"struct".field_names) |name| {
                if (@hasField(D.Options, name)) @field(o, name) = @field(options, name);
            }
            return .{
                .impl = @unionInit(Union, @tagName(tag), D.init(reader, o)),
                .frames = 0,
                .done = false,
            };
        },
    }
}

/// A decoder for whatever format `reader`'s input is, found by
/// `image.detect` from its first bytes, which stay in the reader.
pub fn initDetect(reader: *Io.Reader, options: decode.Options) error{ ReadFailed, UnknownFormat, Unsupported }!Decoder {
    reader.fill(detect.prefix_len) catch |e| switch (e) {
        error.EndOfStream => {},
        error.ReadFailed => return error.ReadFailed,
    };
    const found = detect.detect(reader.buffered()) orelse return error.UnknownFormat;
    return init(found, reader, options);
}

pub fn format(d: *const Decoder) Format {
    return d.impl;
}

/// See the format's `decodeConfig`.
pub fn decodeConfig(d: *Decoder) Error!decode.Config {
    switch (d.impl) {
        inline else => |*impl| return impl.decodeConfig(),
    }
}

/// See the format's `decodeFrame`.
pub fn decodeFrame(d: *Decoder, dst: PixelBuffer, work: []u8) Error!?decode.Frame {
    switch (d.impl) {
        inline else => |*impl| {
            const frame = try impl.decodeFrame(dst, work);
            if (frame == null) d.done = true else d.frames += 1;
            return frame;
        },
    }
}

/// The frame the next `decodeFrame` call returns, read before it draws
/// anything, or null where that call returns null; see the format's
/// `decodeFrameConfig`. A format without one has at most one frame, and
/// its frame is the whole canvas, as its `decodeFrame` returns it; a format
/// that may have more frames and lacks one is `Unsupported` here.
pub fn decodeFrameConfig(d: *Decoder) Error!?decode.Frame {
    switch (d.impl) {
        inline else => |*impl| {
            if (comptime @hasDecl(@TypeOf(impl.*), "decodeFrameConfig")) return impl.decodeFrameConfig();
            const config = try impl.decodeConfig();
            const count = config.frame_count orelse return error.Unsupported;
            if (count > 1) return error.Unsupported;
            if (d.frames >= count) return null;
            return decode.stillFrame(config.width, config.height, config.is_opaque);
        },
    }
}

/// The config `decodeConfig` returned, updated with what the format found
/// after its frames, such as TGA's footer or a PNG's chunks after its image
/// data: null until `decodeFrame` has returned null. A format reports those
/// with an optional `applyTrailer(*const Self, *Config) void`, which sets
/// the fields it found late and leaves the rest; without one this is the
/// config as `decodeConfig` returned it.
pub fn finalConfig(d: *Decoder) ?decode.Config {
    if (!d.done) return null;
    switch (d.impl) {
        inline else => |*impl| return withTrailer(impl),
    }
}

/// `impl`'s config, with its `applyTrailer` applied if it has one.
fn withTrailer(impl: anytype) ?decode.Config {
    // JPEG XL also reports metadata it learned while reading frames.
    var config = impl.decodeConfig() catch return null;
    if (@hasDecl(@TypeOf(impl.*), "applyTrailer")) impl.applyTrailer(&config);
    return config;
}

test "detect and decode" {
    const file = "qoif\x00\x00\x00\x01\x00\x00\x00\x01\x04\x00\xfe\x01\x02\x03" ++ @as([7]u8, @splat(0)) ++ "\x01";
    var r: Io.Reader = .fixed(file);
    var d: Decoder = try .initDetect(&r, .{});
    try testing.expectEqual(Format.qoi, d.format());
    const config = try d.decodeConfig();
    var out: [3]u8 = undefined;
    _ = (try d.decodeFrame(try PixelBuffer.init(&out, .bgr8, config.width, config.height), &.{})).?;
    try testing.expectEqualSlices(u8, &.{ 3, 2, 1 }, &out);
    try testing.expectEqual(null, try d.decodeFrame(try PixelBuffer.init(&out, .bgr8, 1, 1), &.{}));

    r = .fixed("not an image");
    try testing.expectError(error.UnknownFormat, Decoder.initDetect(&r, .{}));
    r = .fixed("");
    try testing.expectError(error.UnknownFormat, Decoder.initDetect(&r, .{}));
    try testing.expect(supports(.qoi));
    if (!supports(.tga)) {
        r = .fixed(file);
        try testing.expectError(error.Unsupported, Decoder.init(.tga, &r, .{}));
    }
    // Options reach the format's decoder.
    r = .fixed(file);
    d = try .init(.qoi, &r, .{ .limits = .{ .max_pixels = 0 } });
    try testing.expectError(error.ImageTooLarge, d.decodeConfig());
}

// CRC-32 of the reference decoder's tightly packed pixels (the named
// test/oracle op with pixels requested). Use byte formats on every CPU.
fn expectPixels(path: []const u8, width: u32, height: u32, fmt: PixelFormat, crc: u32) !void {
    errdefer print("reference image: {s}\n", .{path});
    const gpa = testing.allocator;
    const file = try Io.Dir.cwd().readFileAlloc(testing.io, path, gpa, .limited(1 << 16));
    defer gpa.free(file);
    var r: Io.Reader = .fixed(file);
    var d: Decoder = try .initDetect(&r, .{ .seeker = .fixed(&r) });
    const config = try d.decodeConfig();
    try testing.expectEqual(width, config.width);
    try testing.expectEqual(height, config.height);
    const work = try gpa.alloc(u8, config.work_len);
    defer gpa.free(work);
    const pixels = try gpa.alloc(u8, PixelBuffer.len(fmt, width, height).?);
    defer gpa.free(pixels);
    const dst: PixelBuffer = try .init(pixels, fmt, width, height);
    try testing.expect(try d.decodeFrame(dst, work) != null);
    try testing.expectEqual(crc, std.hash.Crc32.hash(pixels));
    try testing.expectEqual(null, try d.decodeFrame(dst, work));
}

test "bmp known answers: Wuffs" {
    try expectPixels("corpus/vendor/bmpsuite/g/pal4rle.bmp", 127, 64, .rgba8, 0xd9b99f86);
    try expectPixels("corpus/vendor/bmpsuite/g/pal8os2.bmp", 127, 64, .rgba8, 0x0dc3db86);
    try expectPixels("corpus/vendor/bmpsuite/g/pal8v5.bmp", 127, 64, .rgba8, 0x0dc3db86);
    try expectPixels("corpus/vendor/bmpsuite/g/rgb16-565.bmp", 127, 64, .rgba8, 0xe14168e5);
}

test "ico and cur known answers: ImageMagick" {
    try expectPixels("corpus/vendor/generated/ico/png-one.ico", 32, 32, .rgba8, 0xa74df32c);
    try expectPixels("corpus/vendor/generated/cur/rgba32-one.cur", 32, 32, .rgba8, 0xcd7f3158);
}

test "tga known answers: Wuffs for five-bit expansion, ImageMagick for right origin" {
    try expectPixels("corpus/vendor/generated/tga/rgb15-RLE.tga", 32, 32, .rgba8, 0x0850a89e);
    try expectPixels("corpus/vendor/generated/tga/rgba32-RLE-bottom-right.tga", 32, 32, .rgba8, 0xe2b1f1ad);
    // ImageMagick misreads 16-bit indices. From corpus/gen/tga.sh: eight
    // 24-pixel runs at palette offsets 41*i, then 64 pixels at 3*i,
    // reversing each 16-pixel row for the top-right origin.
    try expectPixels("corpus/vendor/generated/tga/cmap24-index16-RLE-crossing.tga", 16, 16, .rgba8, 0x2963fd32);
}

test "netpbm known answers: ImageMagick, Wuffs for high-byte narrowing" {
    try expectPixels("corpus/vendor/generated/netpbm/gray-alpha8.pam", 32, 32, .rgba8, 0x905d5b60);
    try expectPixels("corpus/vendor/generated/netpbm/gray-plain.pbm", 32, 32, .rgba8, 0xcb8a77b9);
    try expectPixels("corpus/vendor/generated/netpbm/rgb5-raw.ppm", 32, 32, .rgba8, 0x19b4d84e);
    try expectPixels("corpus/vendor/generated/netpbm/rgb16-raw.ppm", 32, 32, .rgba8, 0xf3bb75e6);
}

test "wbmp known answers: Wuffs" {
    try expectPixels("corpus/vendor/generated/wbmp/29x17.wbmp", 29, 17, .rgba8, 0x332aac50);
}

test "qoi known answers: qoi.h" {
    try expectPixels("corpus/vendor/generated/qoi/basn6a08.qoi", 32, 32, .rgba8, 0xa74df32c);
    try expectPixels("corpus/vendor/generated/qoi/f03n2c08.qoi", 32, 32, .rgb8, 0x31645d89);
}

test "png known answers: libpng" {
    try expectPixels("corpus/vendor/pngsuite/basi6a16.png", 32, 32, .rgba8, 0x285be560);
    try expectPixels("corpus/vendor/pngsuite/basi3p02.png", 32, 32, .rgba8, 0xe4dbb6bc);
    try expectPixels("corpus/vendor/pngsuite/tbrn2c08.png", 32, 32, .rgba8, 0x0370ef89);
}

test "jpeg known answers: libjpeg-turbo" {
    try expectPixels("corpus/vendor/generated/jpeg/arith-progressive-restart.jpg", 32, 32, .rgb8, 0x4f41196d);
    try expectPixels("corpus/vendor/generated/jpeg/cmyk-422-restart.jpg", 39, 39, .rgb8, 0xa8adc90a);
    try expectPixels("corpus/vendor/generated/jpeg/lossless-psv7.jpg", 39, 39, .rgb8, 0xc06d7da1);
    try expectPixels("corpus/vendor/generated/jpeg/p12-progressive.jpg", 39, 39, .rgb8, 0x5691423c);
}

test "tiff known answers: libtiff RGBA" {
    const dir = "corpus/vendor/generated/tiff/";
    try expectPixels(dir ++ "gray1-g4-lsb.tif", 32, 32, .rgba8_premul, 0x0da28714);
    try expectPixels(dir ++ "gray1-g3-2d-fill.tif", 32, 32, .rgba8_premul, 0x0da28714);
    try expectPixels(dir ++ "rgb8-planar-lzw-pred2.tif", 32, 32, .rgba8_premul, 0x2fb54036);
    try expectPixels(dir ++ "rgb8-packbits-be-bigtiff-tiles.tif", 32, 32, .rgba8_premul, 0x2fb54036);
    try expectPixels(dir ++ "rgb8-zip-bigtiff.tif", 32, 32, .rgba8_premul, 0x2fb54036);
}

test "a seeker reaches the format's decoder" {
    if (comptime !supports(.ico)) return error.SkipZigTest;
    // An ICO of two 1 by 1, 32-bit entries: the directory lists A at 86,
    // then B at 38, behind it. A's pixel is (3, 2, 1, 255), B's (6, 5, 4, 128).
    const info = "\x28\x00\x00\x00\x01\x00\x00\x00\x02\x00\x00\x00\x01\x00\x20\x00" ++ @as([24]u8, @splat(0));
    const file = "\x00\x00\x01\x00\x02\x00" ++
        "\x01\x01\x00\x00\x01\x00\x20\x00\x30\x00\x00\x00\x56\x00\x00\x00" ++
        "\x01\x01\x00\x00\x01\x00\x20\x00\x30\x00\x00\x00\x26\x00\x00\x00" ++
        info ++ "\x04\x05\x06\x80" ++ @as([4]u8, @splat(0)) ++
        info ++ "\x01\x02\x03\xff" ++ @as([4]u8, @splat(0));
    var out: [4]u8 = undefined;
    const dst: PixelBuffer = try .init(&out, .rgba8, 1, 1);
    for ([_]bool{ true, false }) |seek| {
        var r: Io.Reader = .fixed(file);
        var d: Decoder = try .initDetect(&r, .{ .seeker = if (seek) .fixed(&r) else null });
        try testing.expectEqual(Format.ico, d.format());
        const config = try d.decodeConfig();
        try testing.expectEqual(2, config.frame_count);
        // Room for a PNG entry, which the directory cannot rule out.
        const work = try testing.allocator.alloc(u8, config.work_len);
        defer testing.allocator.free(work);
        _ = (try d.decodeFrame(dst, work)).?;
        try testing.expectEqualSlices(u8, &.{ 3, 2, 1, 255 }, &out);
        if (seek) {
            try testing.expectEqual(1, (try d.decodeFrame(dst, work)).?.index);
            try testing.expectEqualSlices(u8, &.{ 6, 5, 4, 128 }, &out);
            try testing.expectEqual(null, try d.decodeFrame(dst, work));
        } else {
            try testing.expectError(error.EntryBehind, d.decodeFrame(dst, work));
        }
    }
}

test "the final config, with what followed the frames" {
    // QOI has nothing after its pixels: its config, once the frames end.
    const file = "qoif\x00\x00\x00\x01\x00\x00\x00\x01\x04\x00\xfe\x01\x02\x03" ++ @as([7]u8, @splat(0)) ++ "\x01";
    var r: Io.Reader = .fixed(file);
    var d: Decoder = try .initDetect(&r, .{});
    const config = try d.decodeConfig();
    try testing.expectEqual(null, d.finalConfig());
    var out: [3]u8 = undefined;
    const dst: PixelBuffer = try .init(&out, .rgb8, 1, 1);
    _ = (try d.decodeFrame(dst, &.{})).?;
    try testing.expectEqual(null, d.finalConfig());
    try testing.expectEqual(null, try d.decodeFrame(dst, &.{}));
    try testing.expectEqual(config, d.finalConfig().?);
    // A decode that fails has none.
    r = .fixed(file[0 .. file.len - 1]);
    d = try .initDetect(&r, .{});
    _ = try d.decodeConfig();
    try testing.expectError(error.Truncated, d.decodeFrame(dst, &.{}));
    try testing.expectError(error.Truncated, d.decodeFrame(dst, &.{}));
    try testing.expectEqual(null, d.finalConfig());

    // A format with a trailer sets what it found late and keeps the rest.
    const Late = struct {
        const Self = @This();
        fn decodeConfig(_: *Self) error{}!decode.Config {
            return .{
                .width = 2,
                .height = 3,
                .native = .rgba8,
                .metadata = .{
                    .gamma = 45455,
                    .orientation = .top_left,
                    .transfer = null,
                    .primaries = null,
                    .intensity_target = null,
                    .cicp = null,
                    .mastering_display = null,
                    .content_light_level = null,
                    .jpeg_reconstruction = false,
                    .gain_map = false,
                    .density = null,
                    .icc = null,
                    .exif = null,
                    .xmp = null,
                },
                .frame_count = null,
                .loop_count = null,
                .work_len = 0,
                .is_opaque = false,
                .background = null,
            };
        }
        pub fn applyTrailer(_: *const Self, c: *decode.Config) void {
            c.background = .{ 1, 2, 3, 255 };
            c.metadata.orientation = .right_top;
        }
    };
    var late: Late = .{};
    const final = withTrailer(&late).?;
    try testing.expectEqual(.{ 2, 3, 45455 }, .{ final.width, final.height, final.metadata.gamma.? });
    try testing.expectEqual(.{ 1, 2, 3, 255 }, final.background.?);
    try testing.expectEqual(.right_top, final.metadata.orientation);
}

test "the next frame's config, before it is drawn" {
    var out: [4]u8 = undefined;
    // QOI has no decodeFrameConfig: its one frame is the canvas.
    const qoi = "qoif\x00\x00\x00\x01\x00\x00\x00\x01\x04\x00\xfe\x01\x02\x03" ++ @as([7]u8, @splat(0)) ++ "\x01";
    var r: Io.Reader = .fixed(qoi);
    var d: Decoder = try .initDetect(&r, .{});
    const dst: PixelBuffer = try .init(&out, .rgba8, 1, 1);
    const next = (try d.decodeFrameConfig()).?;
    try testing.expectEqual(next, (try d.decodeFrameConfig()).?);
    try testing.expectEqual(next, (try d.decodeFrame(dst, &.{})).?);
    try testing.expectEqual(null, try d.decodeFrameConfig());
    try testing.expectEqual(null, try d.decodeFrame(dst, &.{}));
    // GIF has its own: a 1 by 1 image, palette index 0.
    if (comptime supports(.gif)) {
        const gif = "GIF89a\x01\x00\x01\x00\x80\x00\x00" ++ "\x0a\x14\x1e\x00\x00\x00" ++
            "\x2c\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02\x44\x01\x00\x3b";
        r = .fixed(gif);
        d = try .initDetect(&r, .{});
        const config = try d.decodeConfig();
        var work: [1 << 17]u8 = undefined;
        const g = (try d.decodeFrameConfig()).?;
        try testing.expectEqual(g, (try d.decodeFrame(dst, work[0..config.work_len])).?);
        try testing.expectEqualSlices(u8, &.{ 10, 20, 30, 255 }, &out);
        try testing.expectEqual(null, try d.decodeFrameConfig());
    }
    // Netpbm's raw files do not say how many images follow; its own
    // decodeFrameConfig finds out.
    if (comptime supports(.netpbm)) {
        r = .fixed("P5 1 1 255\n\x07");
        d = try .initDetect(&r, .{});
        const p = (try d.decodeFrameConfig()).?;
        try testing.expectEqual(p, (try d.decodeFrame(try PixelBuffer.init(out[0..1], .gray8, 1, 1), &.{})).?);
        try testing.expectEqual(null, try d.decodeFrameConfig());
    }
}
