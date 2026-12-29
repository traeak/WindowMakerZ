//! What programs need besides widgets: messages, the files of the user, property lists and timers.
//!
//! WUtil has most of it with an interface for C, but not the property lists and paths. Programs import both as modules, so that each has only one of it.

const common = @import("common.zig");

pub const files = @import("files.zig");
pub const handlers = @import("handlers.zig");
pub const message = @import("message.zig");
pub const paths = @import("paths.zig");
pub const proplist = @import("proplist.zig");
pub const words = @import("words.zig");

pub const AbortHandler = common.AbortHandler;
pub const cut = common.cut;
pub const dupe = common.dupe;
pub const err = common.err;
pub const exhausted = common.exhausted;
pub const fatal = common.fatal;
pub const gpa = common.gpa;
pub const io = common.io;
pub const setAbortHandler = common.setAbortHandler;
pub const sleep = common.sleep;
pub const start = common.start;
pub const tr = common.tr;
pub const warning = common.warning;

test {
    _ = common;
    _ = @import("migrate.zig");
    _ = files;
    _ = handlers;
    _ = message;
    _ = paths;
    _ = proplist;
    _ = words;
}
