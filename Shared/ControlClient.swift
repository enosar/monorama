import Darwin
import Foundation

enum ControlClientError: LocalizedError {
    case appNotRunning
    case socketPathTooLong
    case connectionFailed(String)
    case writeFailed(String)
    case noResponse
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .appNotRunning:
            return "Monorama is not running."
        case .socketPathTooLong:
            return "The control socket path is too long."
        case let .connectionFailed(detail):
            return "Could not connect to Monorama: \(detail)"
        case let .writeFailed(detail):
            return "Could not send the request: \(detail)"
        case .noResponse:
            return "Monorama did not return a response."
        case let .invalidResponse(detail):
            return "Monorama returned an invalid response: \(detail)"
        }
    }
}

struct ControlClient {
    private let socketURL: URL

    init(socketURL: URL = ControlChannel.socketURL()) {
        self.socketURL = socketURL
    }

    func send(_ request: ControlRequest) throws -> ControlResponse {
        let fd = try openConnection()
        defer { close(fd) }
        var data = try JSONEncoder().encode(request)
        data.append(0x0A)
        try sendAll(data, to: fd)
        return try readResponse(from: fd)
    }

    private func openConnection() throws -> Int32 {
        let bytes = Array(socketURL.path.utf8)
        var address = sockaddr_un()
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw ControlClientError.socketPathTooLong
        }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            destination.copyBytes(from: bytes)
            destination[bytes.count] = 0
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ControlClientError.connectionFailed(String(cString: strerror(errno)))
        }

        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 60, tv_usec: 0)
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &timeout,
            socklen_t(MemoryLayout<timeval>.size)
        )

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let errorNumber = errno
            close(fd)
            if errorNumber == ENOENT || errorNumber == ECONNREFUSED {
                throw ControlClientError.appNotRunning
            }
            throw ControlClientError.connectionFailed(String(cString: strerror(errorNumber)))
        }
        return fd
    }

    private func sendAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let count = Darwin.send(fd, base.advanced(by: offset), raw.count - offset, 0)
                guard count > 0 else {
                    throw ControlClientError.writeFailed(String(cString: strerror(errno)))
                }
                offset += count
            }
        }
    }

    private func readResponse(from fd: Int32) throws -> ControlResponse {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while data.count < 1_048_576 {
            let count = chunk.withUnsafeMutableBytes {
                Darwin.recv(fd, $0.baseAddress, $0.count, 0)
            }
            if count <= 0 { break }
            data.append(contentsOf: chunk[0 ..< count])
            if data.contains(0x0A) { break }
        }
        guard let newline = data.firstIndex(of: 0x0A) else {
            throw ControlClientError.noResponse
        }
        do {
            return try JSONDecoder().decode(ControlResponse.self, from: Data(data[..<newline]))
        } catch {
            throw ControlClientError.invalidResponse(error.localizedDescription)
        }
    }
}
