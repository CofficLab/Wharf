import Darwin
import Foundation

/// Docker Engine API 的最小 HTTP/1.1 客户端：直连本地 unix domain socket。
///
/// macOS 的 `URLSession` 不支持 unix socket，这里用 POSIX socket 实现
/// `GET → 完整响应` 的同步语义，再包一层 async。只读场景足够：
/// 所有请求带 `Connection: close`，读到 EOF 即结束，不维护连接池。
public final class DockerEngineClient: @unchecked Sendable {
    public let socketPath: String

    private let queue = DispatchQueue(
        label: "com.coffic.wharf.docker-client",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    // MARK: - Public API

    /// 引擎探活：`GET /_ping` 返回 `OK`。
    public func ping() async -> Bool {
        do {
            let data = try await get("/_ping", timeout: 2)
            return String(decoding: data, as: UTF8.self).hasPrefix("OK")
        } catch {
            return false
        }
    }

    public func fetchVersion() async throws -> DockerEngineVersion {
        try await fetchJSON(DockerEngineVersion.self, path: "/version")
    }

    public func listContainers(all: Bool = true) async throws -> [DockerContainerSummary] {
        try await fetchJSON([DockerContainerSummary].self, path: "/containers/json?all=\(all ? 1 : 0)")
    }

    public func containerLogs(container: String, tail: Int = 200) async throws -> String {
        let encoded = Self.encodePathComponent(container)
        let limit = min(max(tail, 1), 2000)
        let data = try await get(
            "/containers/\(encoded)/logs?stdout=1&stderr=1&timestamps=0&tail=\(limit)",
            timeout: 20
        )
        return Self.demultiplexLogs(data)
    }

    public func fetchJSON<T: Decodable>(_ type: T.Type, path: String) async throws -> T {
        let data = try await get(path)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw DockerClientError.decoding(String(describing: error))
        }
    }

    public func get(_ path: String, timeout: TimeInterval = 15) async throws -> Data {
        try await request("GET", path, timeout: timeout)
    }

    /// POST / DELETE 等会改动引擎状态的请求。204 无内容也算成功。
    public func request(_ method: String, _ path: String, timeout: TimeInterval = 30) async throws -> Data {
        let socketPath = self.socketPath
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let response = try Self.perform(
                        method: method,
                        socketPath: socketPath,
                        path: path,
                        timeout: timeout
                    )
                    guard (200..<300).contains(response.status) else {
                        let body = String(decoding: response.body.prefix(2000), as: UTF8.self)
                        continuation.resume(
                            throwing: DockerClientError.badStatus(
                                code: response.status,
                                body: Self.extractDockerMessage(from: body)
                            )
                        )
                        return
                    }
                    continuation.resume(returning: response.body)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Container lifecycle

    public func startContainer(_ id: String) async throws {
        _ = try await request("POST", "/containers/\(Self.encodePathComponent(id))/start")
    }

    public func stopContainer(_ id: String, timeoutSeconds: Int = 10) async throws {
        let t = max(0, min(timeoutSeconds, 120))
        _ = try await request("POST", "/containers/\(Self.encodePathComponent(id))/stop?t=\(t)")
    }

    public func restartContainer(_ id: String, timeoutSeconds: Int = 10) async throws {
        let t = max(0, min(timeoutSeconds, 120))
        _ = try await request("POST", "/containers/\(Self.encodePathComponent(id))/restart?t=\(t)")
    }

    public func removeContainer(_ id: String, force: Bool, removeVolumes: Bool) async throws {
        let query = "force=\(force ? 1 : 0)&v=\(removeVolumes ? 1 : 0)"
        _ = try await request("DELETE", "/containers/\(Self.encodePathComponent(id))?\(query)")
    }

    public static func extractDockerMessage(from body: String) -> String {
        guard
            let data = body.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = object["message"] as? String,
            !message.isEmpty
        else {
            return body
        }
        return message
    }

    // MARK: - Socket transport

    public struct RawResponse {
        public let status: Int
        public let headers: [String: String]
        public let body: Data
    }

    private static func perform(
        method: String,
        socketPath: String,
        path: String,
        timeout: TimeInterval
    ) throws -> RawResponse {
        let fd = try connect(socketPath: socketPath, timeout: timeout)
        defer { close(fd) }

        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        let request = "\(method) \(normalizedPath) HTTP/1.1\r\n"
            + "Host: docker\r\n"
            + "Accept: application/json\r\n"
            + "User-Agent: Wharf/0.1\r\n"
            + "Content-Length: 0\r\n"
            + "Connection: close\r\n"
            + "\r\n"
        try writeAll(fd: fd, data: Data(request.utf8))
        let raw = try readToEnd(fd: fd)
        return try parseHTTPResponse(raw)
    }

    private static func connect(socketPath: String, timeout: TimeInterval) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8) + [0]
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count <= capacity else {
            throw DockerClientError.endpointTooLong(socketPath)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DockerClientError.transport("socket() failed: errno \(errno)")
        }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let size = socklen_t(MemoryLayout<sockaddr_un>.stride)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(fd, sockaddrPointer, size)
            }
        }
        guard result == 0 else {
            let code = errno
            close(fd)
            throw DockerClientError.notReachable(socketPath: socketPath, errno: code)
        }
        return fd
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var sent = 0
            while sent < buffer.count {
                let written = write(fd, base.advanced(by: sent), buffer.count - sent)
                if written <= 0 {
                    if errno == EINTR { continue }
                    throw DockerClientError.transport("write failed: errno \(errno)")
                }
                sent += written
            }
        }
    }

    private static func readToEnd(fd: Int32) throws -> Data {
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                output.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                throw DockerClientError.transport("read failed: errno \(errno)")
            }
        }
        return output
    }

    // MARK: - HTTP parsing

    public static func parseHTTPResponse(_ data: Data) throws -> RawResponse {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator) else {
            throw DockerClientError.malformedResponse("missing header terminator")
        }
        let headerText = String(decoding: data[..<headerEnd.lowerBound], as: UTF8.self)
        let rawBody = data[headerEnd.upperBound...]

        var lines = headerText.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            throw DockerClientError.malformedResponse("missing status line")
        }
        let statusParts = statusLine.split(separator: " ", maxSplits: 2)
        guard statusParts.count >= 2, let status = Int(statusParts[1]) else {
            throw DockerClientError.malformedResponse("bad status line: \(statusLine)")
        }
        lines.removeFirst()

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let body: Data
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            body = try dechunk(rawBody)
        } else if let lengthText = headers["content-length"], let length = Int(lengthText) {
            body = rawBody.prefix(min(length, rawBody.count))
        } else {
            body = Data(rawBody)
        }
        return RawResponse(status: status, headers: headers, body: body)
    }

    static func dechunk(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        var output = Data()
        var index = 0
        while index < bytes.count {
            guard let lineEnd = indexOfCRLF(bytes, from: index) else {
                throw DockerClientError.malformedResponse("chunk size missing CRLF")
            }
            let sizeText = String(decoding: bytes[index..<lineEnd], as: UTF8.self)
                .split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw DockerClientError.malformedResponse("bad chunk size: \(sizeText)")
            }
            if size == 0 { break }
            let start = lineEnd + 2
            let end = start + size
            guard end <= bytes.count else {
                throw DockerClientError.malformedResponse("chunk exceeds body length")
            }
            output.append(contentsOf: bytes[start..<end])
            index = end + 2
        }
        return output
    }

    private static func indexOfCRLF(_ bytes: [UInt8], from index: Int) -> Int? {
        var cursor = index
        while cursor + 1 < bytes.count {
            if bytes[cursor] == 0x0D, bytes[cursor + 1] == 0x0A {
                return cursor
            }
            cursor += 1
        }
        return nil
    }

    // MARK: - Docker log frames

    /// 非 TTY 容器的日志是 8 字节头 + 载荷的复用流：
    /// `[stream(1)] [0,0,0] [length(4, big-endian)]`。TTY 容器则是裸文本。
    /// 解析失败（或为裸文本）时按 UTF-8 原文返回。
    public static func demultiplexLogs(_ data: Data) -> String {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { return "" }

        var output = Data()
        var index = 0
        var sawFrame = false
        while index < bytes.count {
            guard index + 8 <= bytes.count, bytes[index] <= 2 else {
                return String(decoding: bytes, as: UTF8.self)
            }
            let length = (Int(bytes[index + 4]) << 24)
                | (Int(bytes[index + 5]) << 16)
                | (Int(bytes[index + 6]) << 8)
                | Int(bytes[index + 7])
            let start = index + 8
            guard length >= 0, start + length <= bytes.count else {
                return String(decoding: bytes, as: UTF8.self)
            }
            output.append(contentsOf: bytes[start..<(start + length)])
            index = start + length
            sawFrame = true
        }
        return sawFrame ? String(decoding: output, as: UTF8.self) : String(decoding: bytes, as: UTF8.self)
    }

    static func encodePathComponent(_ value: String) -> String {
        let allowed = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-/"
        )
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

public enum DockerClientError: Error, LocalizedError, Sendable, Equatable {
    case endpointTooLong(String)
    case notReachable(socketPath: String, errno: Int32)
    case transport(String)
    case malformedResponse(String)
    case badStatus(code: Int, body: String)
    case decoding(String)
    case noEngine

    public var errorDescription: String? {
        switch self {
        case .endpointTooLong(let path):
            return "Docker socket 路径过长：\(path)"
        case .notReachable(let path, let code):
            return "无法连接 Docker Engine（\(path)，errno \(code)）"
        case .transport(let message):
            return "Docker 连接错误：\(message)"
        case .malformedResponse(let message):
            return "Docker 响应无法解析：\(message)"
        case .badStatus(let code, let body):
            return "Docker 返回 HTTP \(code)：\(body)"
        case .decoding(let message):
            return "Docker 响应解码失败：\(message)"
        case .noEngine:
            return "没有找到可用的 Docker Engine"
        }
    }
}
