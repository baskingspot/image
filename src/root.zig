//! Image decoders and encoders in Zig with no C: PNG, JPEG, GIF, WebP, TIFF,
//! JPEG XL, and more. Nothing allocates: callers own every buffer. Each
//! format is a namespace with a `Decoder`, and an `encode` once it has an
//! encoder (see `EncodeError`); `Decoder` here decodes any of them, and
//! `detect` names a file's format.

const std = @import("std");
const testing = std.testing;

const decode = @import("decode.zig");
const detection = @import("detect.zig");

pub const convert = @import("convert.zig");
pub const Blob = decode.Blob;
pub const BlobSink = decode.BlobSink;
pub const Config = decode.Config;
pub const Density = decode.Density;
pub const DecodeError = decode.Error;
pub const flicks_per_second = decode.flicks_per_second;
pub const Frame = decode.Frame;
pub const Limits = decode.Limits;
pub const Metadata = decode.Metadata;
pub const min_buffer_len = decode.min_buffer_len;
pub const DecodeOptions = decode.Options;
pub const Orientation = decode.Orientation;
pub const Seeker = decode.Seeker;
pub const Transfer = decode.Transfer;
pub const Decoder = @import("Decoder.zig");
pub const detect = detection.detect;
pub const Format = detection.Format;
pub const detect_prefix_len = detection.prefix_len;
pub const EncodeError = @import("encode.zig").Error;
pub const exif = @import("exif.zig");
pub const pixel = @import("pixel.zig");
pub const PixelBuffer = pixel.PixelBuffer;
pub const PixelFormat = pixel.PixelFormat;
pub const resize = @import("resize.zig");

// The formats, one line each.
pub const bmp = @import("bmp/root.zig");
pub const ico = @import("ico/root.zig");
pub const gif = @import("gif/root.zig");
pub const png = @import("png/root.zig");
pub const jpeg = @import("jpeg/root.zig");
pub const qoi = @import("qoi/root.zig");
pub const tga = @import("tga/root.zig");
pub const netpbm = @import("netpbm/root.zig");
pub const wbmp = @import("wbmp/root.zig");
pub const webp = @import("webp/root.zig");
pub const tiff = @import("tiff/root.zig");
pub const jxl = @import("jxl/root.zig");

test {
    testing.refAllDecls(@This());
    _ = decode;
    _ = detection;
    _ = @import("compress");
}
