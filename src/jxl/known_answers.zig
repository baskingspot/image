// Reference files and pixels from libjxl 0.12.0. The source is a 3x2
// RGB_ALPHA PAM, MAXVAL 65535, with these samples in big-endian order.
// Include nonzero RGB under transparent alpha and a repeated pixel.
const std = @import("std");
const Io = std.Io;
const testing = std.testing;

const PixelBuffer = @import("../pixel.zig").PixelBuffer;
const jxl = @import("root.zig");

const rgba = [24]u16{
    0x0001, 0xabcd, 0xfffe, 0xffff,
    0x4321, 0x1234, 0x7fff, 0x8000,
    0xff00, 0x6543, 0x2345, 0x0001,
    0x0000, 0x8000, 0xffff, 0x0000,
    0xffff, 0x0000, 0x1234, 0xffff,
    0x4321, 0x1234, 0x7fff, 0x8000,
};

fn bytes(comptime hex: []const u8) [hex.len / 2]u8 {
    var buf: [hex.len / 2]u8 = undefined;
    _ = std.fmt.hexToBytes(&buf, hex) catch unreachable;
    return buf;
}

fn decode(file: []const u8) ![24]u16 {
    var r: Io.Reader = .fixed(file);
    var d: jxl.Decoder = .init(&r, .{});
    const c = try d.decodeConfig();
    try testing.expectEqual(3, c.width);
    try testing.expectEqual(2, c.height);
    try testing.expectEqual(.rgba16, c.native);
    var pixels: [24]u16 = undefined;
    const dst: PixelBuffer = try .init(std.mem.asBytes(&pixels), .rgba16, 3, 2);
    const work = try testing.allocator.alloc(u8, c.work_len);
    defer testing.allocator.free(work);
    try testing.expect(try d.decodeFrame(dst, work) != null);
    try testing.expectEqual(null, try d.decodeFrame(dst, work));
    return pixels;
}

test "known answers: libjxl Modular preserves all RGBA16 samples" {
    // cjxl in.pam out.jxl -d 0; djxl out.jxl out.pam --bits_per_sample=16
    const file = bytes("0000000c4a584c200d0a870a00000014667479706a786c20000000006a786c20000000096a786c6c0a000000" ++
        "556a786c63ff0a0840fc087e00282e0408001000f0004b188b15420ac26eab0fc0b7bb80140001e0aff78e06" ++
        "affdffe526fdd33843d8344cf38af247939798e1fac4c72e603ffea70b6507b190c8c37de631");
    try testing.expectEqualSlices(u16, &rgba, &try decode(&file));
}

test "known answers: libjxl VarDCT pixels with lossless alpha" {
    // cjxl in.pam out.jxl -d 2; djxl out.jxl out.pam --bits_per_sample=16
    const file = bytes("0000000c4a584c200d0a870a00000014667479706a786c20000000006a786c20000000096a786c6c0a000000" ++
        "816a786c63ff0a0840fc087e40282e0400508004a001d34f1200800a9551c60d5ecef57cf9a1c362dac67586" ++
        "b6dab6b084b1d99e0b0583848414e0bc3ccc8136faffafffbffebffdfffaffa7795458c0393ca5a692441284" ++
        "6d38350b207afd759ebbe6e6676af580b50aae5750ab3820bf1c1992d9420fe8069940078004");
    const want = [24]u16{
        0x0000, 0xbc70, 0xe51c, 0xffff,
        0x5399, 0x1d89, 0x5d36, 0x8000,
        0xffff, 0x5a9e, 0x44f5, 0x0001,
        0x883c, 0x3c3d, 0xb7fd, 0x0000,
        0xffff, 0x0000, 0x0000, 0xffff,
        0x4433, 0x042f, 0x743c, 0x8000,
    };
    // XYB to sRGB uses floats: allow eight 16-bit steps (plan.md decision 78).
    for (want, try decode(&file), 0..) |ref, got, i| {
        const tolerance: u16 = if (i % 4 == 3) 0 else 8;
        try testing.expect(@max(ref, got) - @min(ref, got) <= tolerance);
    }
}

test "known answers: lossless encoder matches libjxl pixels at every effort" {
    // djxl file.jxl out.pam --bits_per_sample=16 reproduced the source
    // PAM byte for byte at each effort. Check the samples, not how the
    // encoder chose to represent them or our converter's idea of them.
    var input = rgba;
    const src: PixelBuffer = try .init(std.mem.asBytes(&input), .rgba16, 3, 2);
    for (std.enums.values(jxl.Effort)) |effort| {
        const opts: jxl.EncodeOptions = .{ .effort = effort };
        const work = try testing.allocator.alloc(u8, jxl.workLen(opts, 3, 2).?);
        defer testing.allocator.free(work);
        var out: Io.Writer.Allocating = .init(testing.allocator);
        defer out.deinit();
        try jxl.encode(&out.writer, src, opts, work);
        try testing.expectEqualSlices(u16, &rgba, &try decode(out.written()));
    }
}

test "known answers: libjxl JPEG reconstruction with progressive scans and restart markers" {
    // 9x3 P5 gray, MAXVAL 255, raster "abcdefghijklmnopqrstuvwxyz!".
    // cjpeg (libjpeg-turbo 3.2.0) -progressive -restart 1B in.pgm > in.jpg
    // cjxl --lossless_jpeg=1 in.jpg out.jxl; djxl out.jxl out.jpg
    // out.jpg below is byte-identical to in.jpg.
    const file = bytes("0000000c4a584c200d0a870a00000014667479706a786c20000000006a786c20000000156a786c7000000000" ++
        "ff0a10001080a0b811000000796a627264c14d203a8dd0088dd03442cb800000a12109000000e0fc3f412800" ++
        "000080d894ff4f4a00000000c70cfa7f8211000000000df5fbff094600000000430df6fbff00400000412100" ++
        "80f10b0010fc210000000400c10f011000000000000b0880e000104a46494600010100000100010000030000" ++
        "00ec6a786c7080000001e05b0010006403087008700870feff0e80680100858624050000f00000000f000000" ++
        "0000000040c092444ac4dd5c0f400065b216c73750280c4941814c180debb68e313a3a360627cd61c0df0026" ++
        "3a0080030000300100e0041083f5c49d87ce8aa28aafb1b066841049769d6ab116ea32f78d4f5ebae366c407" ++
        "9fa9d476eef35cdf3b4c6eb71a0e8960f9590e693919c5761526c8fba391cea6150d4368ce40920d8fa586bb" ++
        "fe5dd14f52d7894db70637f1790c0882aba46add6c45d9a319dedca0d90000000000004a120909bbdd30ef05" ++
        "41d453a680305ff070056401d000");
    const jpeg = bytes("ffd8ffe000104a46494600010100000100010000ffdb004300080606070605080707070909080a0c140d0c0b" ++
        "0b0c1912130f141d1a1f1e1d1a1c1c20242e2720222c231c1c2837292c30313434341f27393d38323c2e3334" ++
        "32ffc2000b080003000901011100ffc4001500010100000000000000000000000000000306ffdd00040001ff" ++
        "da00080101000000010fffd099ffc4001810000203000000000000000000000000000001031114ffda000801" ++
        "0100010502a47fffd0d129ffc4001610010101000000000000000000000000000032a1ffda0008010100063f" ++
        "027fffd0ac7fffc400171000030100000000000000000000000000000151f0ffda0008010100013f21523fff" ++
        "d0c10fffda0008010100000010ff00ffd07fffc400171000030100000000000000000000000000005161f0ff" ++
        "da0008010100013f10527fffd09770ffd9");
    var r: Io.Reader = .fixed(&file);
    var x: jxl.JpegReconstructor = .init(&r, .{ .seeker = .fixed(&r) });
    const work = try testing.allocator.alloc(u8, try x.workLen());
    defer testing.allocator.free(work);
    var out: [jpeg.len]u8 = undefined;
    var w: Io.Writer = .fixed(&out);
    try x.run(&w, work);
    try testing.expectEqualSlices(u8, &jpeg, w.buffered());
}
