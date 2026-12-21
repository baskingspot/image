//! WebP (RFC 9649): lossless and lossy images with alpha, and animations,
//! decoded by `Decoder`; `encode` writes lossless and `lossy.encode` lossy
//! stills.

const encoder = @import("encode.zig");

pub const Decoder = @import("Decoder.zig");
pub const encode = encoder.encode;
pub const encodeAlpha = encoder.encodeAlpha;
pub const EncodeError = encoder.EncodeError;
pub const EncodeOptions = encoder.EncodeOptions;
pub const workLen = encoder.workLen;
pub const lossy = @import("vp8_encode.zig");

test {
    _ = Decoder;
    _ = encoder;
    _ = @import("encode_codes.zig");
    _ = @import("encode_lz77.zig");
    _ = @import("encode_transform.zig");
    _ = @import("encode_entropy.zig");
    _ = @import("lossless.zig");
    _ = @import("vp8.zig");
    _ = @import("alpha.zig");
    _ = @import("yuv.zig");
    _ = lossy;
}
