//! TGA (Truevision TGA, Targa), version 2.0 and the original format:
//! decode every image type, encode true-color and gray, uncompressed or
//! run-length encoded.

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
