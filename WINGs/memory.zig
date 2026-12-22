const std = @import("std");

/// Memory that never crosses the border to C code, or that C code frees with
/// wfree() or free().
pub const gpa = std.heap.c_allocator;

/// As in wmalloc(), nobody recovers from this.
pub fn oom() noreturn {
    @panic("virtual memory exhausted");
}
