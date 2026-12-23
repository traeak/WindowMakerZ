//! Runs functions that libraries may leave with longjmp().

const c = @import("formats_c");

extern fn r_guard(jump: *c.jmp_buf, function: *const fn (*anyopaque) callconv(.c) void, data: *anyopaque) c_int;

/// Returns false if the function was left. Its `defer` and `errdefer` do not run then, so
/// it has to keep what must be released in `data`.
pub fn run(jump: *c.jmp_buf, data: anytype, comptime function: fn (@TypeOf(data)) void) bool {
    const wrapper = struct {
        fn call(pointer: *anyopaque) callconv(.c) void {
            function(@ptrCast(@alignCast(pointer)));
        }
    };
    return r_guard(jump, &wrapper.call, data) != 0;
}
