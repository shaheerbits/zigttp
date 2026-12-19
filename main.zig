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
    body: []const u8,

    pub fn init(method: []const u8, path: []const u8, version: []const u8) HTTPRequest {
        return .{
            .method = method,
            .path = path,
            .version = version,
            .headers = .empty,
            .body = &.{},
        };
    }

    pub fn setBody(self: *HTTPRequest, gpa: Allocator, body: []const u8) !void {
        self.body = try gpa.dupe(u8, body);
    }

    pub fn addHeader(self: *HTTPRequest, gpa: Allocator, header: Header) !void {
        errdefer {
            gpa.free(header.name);
            gpa.free(header.value);
        }
        try self.headers.append(gpa, header);
    }

    pub fn getHeader(self: *const HTTPRequest, name: []const u8) ?[]const u8 {
        for (self.headers.items) |header| {
            if (std.ascii.eqlIgnoreCase(header.name, name)) return header.value;
        }

        return null;
    }

    pub fn deinit(self: *HTTPRequest, gpa: Allocator) void {
        gpa.free(self.method);
        gpa.free(self.path);
        gpa.free(self.version);
        gpa.free(self.body);

        for (self.headers.items) |header| {
            gpa.free(header.name);
            gpa.free(header.value);
        }

        self.headers.deinit(gpa);
    }
};

const HTTPResponse = struct {
    status: []const u8,
    body: []const u8,
    allow: ?[]const u8 = null,

    pub fn fromRequest(request: HTTPRequest) HTTPResponse {
        var status: []const u8 = undefined;
        var body: []const u8 = undefined;
        var allow: ?[]const u8 = null;

        if (memory.eql(u8, request.method, "POST") and memory.eql(u8, request.path, "/echo")) {
            status = "200 OK";
            body = request.body;
        } else if (!memory.eql(u8, request.method, "GET")) {
            status = "405 Method Not Allowed";
            body = "Method Not Allowed";
            allow = "GET";
        } else if (memory.eql(u8, request.path, "/")) {
            status = "200 OK";
            body = "Hello World!";
        } else if (memory.eql(u8, request.path, "/about")) {
            status = "200 OK";
            body = "Welcome to About";
        } else if (memory.eql(u8, request.path, "/contact")) {
            status = "200 OK";
            body = "Contact Us!";
        } else {
            status = "404 Not Found";
            body = "404 Not Found";
        }

        return .{
            .body = body,
            .status = status,
            .allow = allow,
        };
    }

    pub fn write(self: HTTPResponse, tcp_writer: *Io.Writer) !void {
        try tcp_writer.print("HTTP/1.1 {s}\r\n", .{self.status});
        try tcp_writer.writeAll("Content-Type: text/plain\r\n");
        try tcp_writer.print("Content-Length: {}\r\n", .{self.body.len});
        if (self.allow) |allow| {
            try tcp_writer.print("Allow: {s}\r\n", .{allow});
        }
        try tcp_writer.writeAll("\r\n");
        try tcp_writer.writeAll(self.body);

        try tcp_writer.flush();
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

    var tcp_reader_buffer: [2048]u8 = undefined;
    var tcp_reader_state = tcp_connection.reader(io, &tcp_reader_buffer);
    const tcp_reader = &tcp_reader_state.interface;

    const request_line_data = try tcp_reader.takeDelimiterInclusive('\n');
    const request_line = memory.trim(u8, request_line_data, &std.ascii.whitespace);

    var http_request = try parseHTTPRequestLine(gpa, request_line);
    defer http_request.deinit(gpa);

    // try stdout.print("Method: {s}\n", .{http_request.method});
    // try stdout.print("Path: {s}\n", .{http_request.path});
    // try stdout.print("Version: {s}\n", .{http_request.version});

    while (true) {
        const data = try tcp_reader.takeDelimiterInclusive('\n');
        if (memory.eql(u8, data, "\r\n")) break;
        const header_line = memory.trim(u8, data, &std.ascii.whitespace);
        const parsed_header = try parseHttpHeader(gpa, header_line);
        try http_request.addHeader(gpa, parsed_header);
    }

    if (http_request.getHeader("content-length")) |header_value| {
        const content_length = try std.fmt.parseInt(u64, header_value, 10);

        const content_buffer_capacity = 1024;
        if (content_length > content_buffer_capacity) return error.ContentExceedsCapacity;

        const body_length: usize = @intCast(content_length);

        var content_buffer: [content_buffer_capacity]u8 = undefined;
        try tcp_reader.readSliceAll(content_buffer[0..body_length]);

        try http_request.setBody(gpa, content_buffer[0..body_length]);
    } else {
        try stdout.print("Request Body Length Not Provided!\n", .{});
    }

    try stdout.flush();

    var tcp_writer_buffer: [2048]u8 = undefined;
    var tcp_writer_state = tcp_connection.writer(io, &tcp_writer_buffer);
    const tcp_writer = &tcp_writer_state.interface;

    var http_response: HTTPResponse = .fromRequest(http_request);
    try http_response.write(tcp_writer);
}
