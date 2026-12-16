const std = @import("std");
const Io = std.Io;

pub fn main(init: std.process.Init) void {
    const io = init.io;

    // Zig I/O environment setup
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer = Io.File.stdout().writer(io, &stdout_buffer);
    _ = &stdout_file_writer.interface;
}
