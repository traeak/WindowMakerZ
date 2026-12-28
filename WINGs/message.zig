//! What the programs have to say goes to stderr and to the system log.

const message = @import("base").message;

comptime {
    @export(&message.send, .{ .name = "__wmessage" });
}
