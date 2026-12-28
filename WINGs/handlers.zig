//! Functions to call later: after some time, or when there is nothing to do.

const handlers = @import("base").handlers;
const Callback = handlers.Callback;
const Id = handlers.Id;
const Pointer = handlers.Pointer;

export fn WMAddTimerHandler(milliseconds: c_int, callback: *const Callback, data: Pointer) Id {
    return handlers.addTimer(milliseconds, callback, data);
}

/// It is called again and again until it is deleted.
export fn WMAddPersistentTimerHandler(milliseconds: c_int, callback: *const Callback, data: Pointer) Id {
    return handlers.addRepeatingTimer(milliseconds, callback, data);
}

export fn WMDeleteTimerHandler(id: Id) void {
    handlers.deleteTimer(id);
}

/// Deletes only the first one with the data.
export fn WMDeleteTimerWithClientData(data: Pointer) void {
    handlers.deleteTimerWith(data);
}

export fn W_CheckTimerHandlers() void {
    handlers.checkTimers();
}

/// It is called once.
export fn WMAddIdleHandler(callback: *const Callback, data: Pointer) Id {
    return handlers.addIdle(callback, data);
}

export fn WMDeleteIdleHandler(id: Id) void {
    handlers.deleteIdle(id);
}

/// Calls the handlers that are there now. Returns if they have added others.
export fn W_CheckIdleHandlers() c_int {
    return @intFromBool(handlers.checkIdle());
}

/// The callback has to read what is there, or the wait does not wait any more.
export fn W_AddInputHandler(fd: c_int, callback: *const handlers.InputCallback) void {
    handlers.addInput(fd, callback);
}

export fn W_DeleteInputHandler(fd: c_int) void {
    handlers.deleteInput(fd);
}

/// Returns if there is something to read. Otherwise it waits for that, until
/// it is time for the next timer, a signal comes or an input handler was called.
export fn W_WaitForInput(wait: c_int, fd: c_int) c_int {
    return @intFromBool(handlers.waitForInput(wait != 0, fd));
}
