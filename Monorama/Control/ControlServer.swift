import Darwin
import Foundation

/// Accepts local CLI requests over a user-only Unix socket. The server never
/// changes display or input state itself; it forwards work to `AppModel`.
final class ControlServer {
    private let socketURL: URL
    private let fileManager: FileManager
    private let queue = DispatchQueue(label: "dev.monorama.control", qos: .utility)
    private let stateLock = NSLock()

    private var running = false
    private var listenerFD: Int32 = -1
    private weak var model: AppModel?

    init(
        socketURL: URL = ControlChannel.socketURL(),
        fileManager: FileManager = .default
    ) {
        self.socketURL = socketURL
        self.fileManager = fileManager
    }

    deinit {
        stop()
    }

    func start(model: AppModel) {
        stateLock.lock()
        guard !running else {
            stateLock.unlock()
            return
        }
        running = true
        self.model = model
        stateLock.unlock()

        queue.async { [weak self] in self?.run() }
    }

    func stop() {
        stateLock.lock()
        running = false
        let fd = listenerFD
        stateLock.unlock()
        if fd >= 0 {
            _ = shutdown(fd, SHUT_RDWR)
        }
    }

    private var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running
    }

    private func run() {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            markStopped()
            return
        }
        setNoSigPipe(on: fd)

        let directory = socketURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                close(fd)
                markStopped()
                return
            }
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch {
            close(fd)
            markStopped()
            return
        }

        removeSocketFile()
        guard var address = makeAddress() else {
            close(fd)
            markStopped()
            return
        }
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            markStopped()
            return
        }
        let chmodResult = socketURL.path.withCString { chmod($0, 0o600) }
        guard chmodResult == 0, listen(fd, 8) == 0 else {
            close(fd)
            removeSocketFile()
            markStopped()
            return
        }

        stateLock.lock()
        listenerFD = fd
        stateLock.unlock()

        while isRunning {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if isRunning { continue }
                break
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(client)
            }
        }

        close(fd)
        stateLock.lock()
        if listenerFD == fd {
            listenerFD = -1
        }
        stateLock.unlock()
        removeSocketFile()
        markStopped()
    }

    private func handleClient(_ client: Int32) {
        defer { close(client) }
        guard hasSameUser(client) else { return }
        setNoSigPipe(on: client)
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        _ = setsockopt(
            client,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &timeout,
            socklen_t(MemoryLayout<timeval>.size)
        )

        guard let request = readRequest(from: client) else {
            write(ControlResponse(ok: false, message: "Invalid request."), to: client)
            return
        }
        write(response(for: request), to: client)
    }

    private func response(for request: ControlRequest) -> ControlResponse {
        stateLock.lock()
        let model = self.model
        stateLock.unlock()
        guard let model else {
            return ControlResponse(ok: false, message: "Monorama is not ready.")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var result: ControlResponse?
        Task { @MainActor in
            result = await ControlService.response(for: request, model: model)
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + 60) != .timedOut, let result else {
            return ControlResponse(ok: false, message: "The app did not respond in time.")
        }
        return result
    }

    private func readRequest(from client: Int32) -> ControlRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while buffer.count < 64 * 1024 {
            let count = chunk.withUnsafeMutableBytes {
                recv(client, $0.baseAddress, $0.count, 0)
            }
            if count <= 0 { break }
            buffer.append(contentsOf: chunk[0 ..< count])
            if buffer.contains(0x0A) { break }
        }
        guard let newline = buffer.firstIndex(of: 0x0A) else { return nil }
        return try? JSONDecoder().decode(ControlRequest.self, from: Data(buffer[..<newline]))
    }

    private func write(_ response: ControlResponse, to client: Int32) {
        guard var data = try? JSONEncoder().encode(response) else { return }
        data.append(0x0A)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let count = send(client, base.advanced(by: offset), raw.count - offset, 0)
                if count <= 0 { break }
                offset += count
            }
        }
    }

    private func makeAddress() -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        let path = socketURL.path
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            destination.copyBytes(from: bytes)
            destination[bytes.count] = 0
        }
        return address
    }

    private func setNoSigPipe(on fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &one,
            socklen_t(MemoryLayout<Int32>.size)
        )
    }

    /// The socket is already 0600 inside a 0700 directory. This check is
    /// defense in depth against a misconfigured socket permission.
    private func hasSameUser(_ fd: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return false }
        return uid == getuid()
    }

    private func removeSocketFile() {
        socketURL.path.withCString { _ = unlink($0) }
    }

    private func markStopped() {
        stateLock.lock()
        running = false
        stateLock.unlock()
    }
}
