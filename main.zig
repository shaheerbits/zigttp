const std = @import("std");
const Io = std.Io;
const memory = std.mem;
const ArrayList = std.ArrayList;
const Allocator = memory.Allocator;

const Header = struct {
    name: []const u8,
    value: []const u8,
};

const HTTPRequest = struct {
    method: []const u8,
    path: []const u8,
    version: []const u8,
    headers: ArrayList(Header),

    pub fn init(method: []const u8, path: []const u8, version: []const u8) HTTPRequest {
        return .{
            .method = method,
            .path = path,
            .version = version,
            .headers = .empty,
        };
    }

    pub fn addHeader(self: *HTTPRequest, gpa: Allocator, header: Header) !void {
        try self.headers.append(gpa, header);
        errdefer {
            gpa.free(header.name);
            gpa.free(header.value);
        }
    }

    pub fn deinit(self: *HTTPRequest, gpa: Allocator) void {
        gpa.free(self.method);
        gpa.free(self.path);
        gpa.free(self.version);

        for (self.headers.items) |header| {
            gpa.free(header.name);
            gpa.free(header.value);
        }

        self.headers.deinit(gpa);
    }
};

/// Parses the given line as a HTTP request
pub fn parseHTTPRequestLine(gpa: Allocator, line: []const u8) !HTTPRequest {
    var request_line_iter = memory.tokenizeScalar(u8, line, ' ');

    const method = request_line_iter.next() orelse return error.InvalidRequestLine;
    const path = request_line_iter.next() orelse return error.InvalidRequestLine;
    const version = request_line_iter.next() orelse return error.InvalidRequestLine;

    if (!memory.eql(u8, version, "HTTP/1.1")) return error.UnsupportedHttpVersion;
    if (request_line_iter.next() != null) return error.InvalidRequestLine;

    const owned_method = try gpa.dupe(u8, method);
    errdefer gpa.free(owned_method);

    const owned_path = try gpa.dupe(u8, path);
    errdefer gpa.free(owned_path);

    const owned_version = try gpa.dupe(u8, version);
    errdefer gpa.free(owned_version);

    return HTTPRequest.init(
        owned_method,
        owned_path,
        owned_version,
    );
}

/// Parses the given line as a HTTP header
pub fn parseHttpHeader(gpa: Allocator, line: []const u8) !Header {
    const separator_index = memory.findScalar(u8, line, ':') orelse return error.InvalidHeaderLine;

    const name = memory.trim(u8, line[0..separator_index], &std.ascii.whitespace);
    const value = memory.trim(u8, line[separator_index + 1 ..], &std.ascii.whitespace);

    const owned_name = try gpa.dupe(u8, name);
    errdefer gpa.free(owned_name);

    const owned_value = try gpa.dupe(u8, value);
    errdefer gpa.free(owned_value);

    return .{
        .name = owned_name,
        .value = owned_value,
    };
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;

    // Zig I/O environment setup
    var stdout_buffer: [2048]u8 = undefined;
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

    var tcp_reader_buffer: [8192]u8 = undefined;
    var tcp_data_reader = tcp_connection.reader(io, &tcp_reader_buffer);
    const tcp_reader = &tcp_data_reader.interface;

    const first_line = try tcp_reader.takeDelimiterInclusive('\n');
    const request_line = memory.trim(u8, first_line, &std.ascii.whitespace);

    var http_request = try parseHTTPRequestLine(gpa, request_line);
    defer http_request.deinit(gpa);

    try stdout.print("Method: {s}\n", .{http_request.method});
    try stdout.print("Path: {s}\n", .{http_request.path});
    try stdout.print("Version: {s}\n", .{http_request.version});

    while (true) {
        const data = try tcp_reader.takeDelimiterInclusive('\n');
        if (memory.eql(u8, data, "\r\n")) break;
        const header_line = memory.trim(u8, data, &std.ascii.whitespace);
        const parsed_header = try parseHttpHeader(gpa, header_line);
        try http_request.addHeader(gpa, parsed_header);
    }

    for (http_request.headers.items) |header| {
        try stdout.print("{s}: {s}\n", .{ header.name, header.value });
    }

    try stdout.flush();
}
