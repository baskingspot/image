// The codec work bounds can be many MiB even for tiny fixtures. Keep
// testing.allocator's leak checks without Debug filling every unused page
// with undefined on allocation and again on free.
const allocator = @import("std").testing.allocator;

pub fn alloc(len: usize) ![]u8 {
    const ptr = allocator.rawAlloc(len, .of(u8), @returnAddress()) orelse return error.OutOfMemory;
    return ptr[0..len];
}

pub fn free(work: []u8) void {
    allocator.rawFree(work, .of(u8), @returnAddress());
}
