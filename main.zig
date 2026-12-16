const std = @import("std");
const Io = std.Io;
const memory = std.mem;

const HTTPRequest = struct {
    method: []const u8,
    path: []const u8,
    version: []const u8,
};

/// Parses the given line as an HTTP request
pub fn parseHTTPRequestLine(line: []const u8) !HTTPRequest {
    var request_line_iter = memory.tokenizeScalar(u8, line, ' ');

    const method = request_line_iter.next() orelse return error.InvalidRequestLine;
    const path = request_line_iter.next() orelse return error.InvalidRequestLine;
    const version = request_line_iter.next() orelse return error.InvalidRequestLine;

    if (request_line_iter.next() != null) return error.InvalidRequestLine;

    return .{
        .method = method,
        .path = path,
        .version = version,
    };
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    // Zig I/O environment setup
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer = Io.File.stdout().writer(io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    // Parse the IP and Port
    const address = try Io.net.IpAddress.parse("127.0.0.1", 8080);

    // Start listening for incomming connections
    var server = try address.listen(
        io,
        Io.net.IpAddress.ListenOptions{},
    );
    defer server.deinit(io);

    try stdout.print("Listening on 127.0.0.1:{}\n", .{address.getPort()});
    try stdout.writeAll("Waiting for a connection...\n");
    try stdout.flush();

    var tcp_connection = try server.accept(io);
    defer tcp_connection.close(io);

    try stdout.writeAll("Client Connected!\n");
    try stdout.flush();

    var tcp_reader_buffer: [512]u8 = undefined;
    var tcp_data_reader = tcp_connection.reader(io, &tcp_reader_buffer);
    const tcp_reader = &tcp_data_reader.interface;

    const first_line = try tcp_reader.takeDelimiterInclusive('\n');
    const request_line = memory.trim(u8, first_line, &std.ascii.whitespace);
    const http_request = try parseHTTPRequestLine(request_line);

    try stdout.print("Method: {s}\n", .{http_request.method});
    try stdout.print("Path: {s}\n", .{http_request.path});
    try stdout.print("Version: {s}\n", .{http_request.version});

    while (true) {
        const data = try tcp_reader.takeDelimiterInclusive('\n');
        if (memory.eql(u8, data, "\r\n")) break;
        try stdout.print("{s}", .{data});
    }

    try stdout.flush();
}
