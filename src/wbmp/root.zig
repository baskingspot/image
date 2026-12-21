//! WBMP, the WAP Wireless Bitmap, type 0: decode and encode.

const encoder = @import("encode.zig");

pub const Decoder = @import("Decoder.zig");
pub const encode = encoder.encode;
pub const EncodeError = encoder.EncodeError;
pub const EncodeOptions = encoder.EncodeOptions;
pub const workLen = encoder.workLen;

test {
    _ = Decoder;
    _ = encoder;
}
