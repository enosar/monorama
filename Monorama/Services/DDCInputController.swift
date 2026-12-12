//
//  DDCInputController.swift
//  Monorama
//
//  UNVERIFIED ON HARDWARE.
//
//  No hardware has validated this DDC/CI path. Nothing in this file has passed
//  the H04–H06 cases in docs/testing/hardware.md, so the app must not advertise
//  monitor input support based on this code. Support is attempted at runtime and
//  failures are reported as typed errors rather than presented as success.
//
//  This backend talks to the private IOAVService framework through dlopen and
//  dlsym only. No private headers are imported and no private framework is
//  linked at build time. Missing frameworks, symbols, or services degrade to
//  typed errors; this file must never trap because the private API is absent.
//

import CoreGraphics
import Foundation
import IOKit

// MARK: - Runtime-loaded private IOAVService framework

/// ABI of `IOAVServiceCreateWithService(CFAllocatorRef, io_service_t)`.
/// The allocator parameter is only ever nil (the default allocator), and the
/// returned IOAVService is a +1 CF object.
private typealias IOAVCreateWithServiceFunction =
    @convention(c) (UnsafeRawPointer?, UInt32) -> UnsafeMutableRawPointer?

/// ABI of `IOAVServiceReadI2C(IOAVServiceRef, chipAddress, offset, buffer, length)`.
private typealias IOAVReadI2CFunction =
    @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt32, UnsafeMutableRawPointer?, UInt32) -> Int32

/// ABI of `IOAVServiceWriteI2C(IOAVServiceRef, chipAddress, offset, buffer, length)`.
private typealias IOAVWriteI2CFunction =
    @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt32, UnsafeMutableRawPointer?, UInt32) -> Int32

/// Holds the dlopen handle and the three resolved entry points.
///
/// The library is loaded at most once per process. It is intentionally not
/// unloaded: every call site would then have to prove that no in-flight DDC
/// transaction can still reach these pointers.
private final class IOAVLibrary {
    static let shared: IOAVLibrary? = load()

    static let unavailableReason =
        "No DDC/CI display service is available on this Mac."

    let createWithService: IOAVCreateWithServiceFunction
    let readI2C: IOAVReadI2CFunction
    let writeI2C: IOAVWriteI2CFunction

    /// Retained for the lifetime of the process so the symbols above stay valid.
    private let handle: UnsafeMutableRawPointer

    private init(
        handle: UnsafeMutableRawPointer,
        createWithService: IOAVCreateWithServiceFunction,
        readI2C: IOAVReadI2CFunction,
        writeI2C: IOAVWriteI2CFunction
    ) {
        self.handle = handle
        self.createWithService = createWithService
        self.readI2C = readI2C
        self.writeI2C = writeI2C
    }

    private static func load() -> IOAVLibrary? {
        // IOAVService is re-exported by CoreDisplay, SkyLight, and IOKit on
        // macOS versions that no longer ship a standalone IOAVService
        // framework. Try those first, then the framework paths older releases
        // used.
        let candidates = [
            "/System/Library/PrivateFrameworks/CoreDisplay.framework/Versions/A/CoreDisplay",
            "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight",
            "/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit",
            "/System/Library/PrivateFrameworks/IOAVService.framework/IOAVService",
            "/System/Library/PrivateFrameworks/IOAVService.framework/Versions/Current/IOAVService",
            "/System/Library/PrivateFrameworks/IOAVService.framework/Versions/A/IOAVService",
        ]

        for path in candidates {
            guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { continue }
            if let library = library(from: handle) {
                return library
            }
            dlclose(handle)
        }
        return nil
    }

    private static func library(from handle: UnsafeMutableRawPointer) -> IOAVLibrary? {
        guard let createSymbol = dlsym(handle, "IOAVServiceCreateWithService"),
              let readSymbol = dlsym(handle, "IOAVServiceReadI2C"),
              let writeSymbol = dlsym(handle, "IOAVServiceWriteI2C")
        else {
            return nil
        }

        return IOAVLibrary(
            handle: handle,
            createWithService: unsafeBitCast(createSymbol, to: IOAVCreateWithServiceFunction.self),
            readI2C: unsafeBitCast(readSymbol, to: IOAVReadI2CFunction.self),
            writeI2C: unsafeBitCast(writeSymbol, to: IOAVWriteI2CFunction.self)
        )
    }
}

/// Owns one IOAVService reference for the duration of a single DDC transaction.
/// Creation and release are always paired, even when an intermediate call fails.
private final class IOAVServiceHandle {
    let pointer: UnsafeMutableRawPointer

    init(pointer: UnsafeMutableRawPointer) {
        self.pointer = pointer
    }

    deinit {
        // IOAVServiceCreateWithService returns a +1 CF object. Releasing through
        // Unmanaged keeps ARC out of a pointer that came from a plain C call.
        Unmanaged<CFTypeRef>.fromOpaque(UnsafeRawPointer(pointer)).release()
    }
}

// MARK: - Deprecated CoreGraphics bridge

/// ABI of the deprecated `CGDisplayIOServicePort(CGDirectDisplayID)`.
private typealias CGDisplayIOServicePortFunction = @convention(c) (UInt32) -> UInt32

private enum CGDisplayServiceResolver {
    /// Newer SDKs mark `CGDisplayIOServicePort` unavailable at compile time even
    /// though systems that support this path still export it. Resolve it by
    /// name so the project builds against every SDK and reports unavailability
    /// instead of failing to compile or trapping on a missing symbol.
    static let displayIOServicePort: CGDisplayIOServicePortFunction? = {
        // A raw -2 is RTLD_DEFAULT: search every image loaded in the process.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGDisplayIOServicePort") else {
            return nil
        }
        return unsafeBitCast(symbol, to: CGDisplayIOServicePortFunction.self)
    }()
}

// MARK: - DDC/CI controller

struct DDCTransport {
    var write: ([UInt8], UInt32, UInt32) -> Int32
    var read: (Int, UInt32, UInt32) -> (bytes: [UInt8], result: Int32)
}

/// DDC/CI VCP 0x60 input switching over IOAVService I2C.
///
/// All I2C traffic is serialized by a single lock. Reads may be retried a
/// small, bounded number of times because monitors answer slowly; writes are
/// never retried, because a retry after an unknown outcome can switch a monitor
/// twice or leave it on the wrong input.
final class DDCInputController: MonitorInputServicing {
    // MARK: DDC framing

    private enum Frame {
        /// Monitor-to-host reply address.
        static let replyAddress: UInt8 = 0x6E
        /// DDC/CI requests are written at I2C offset 0x51, not offset 0.
        /// The request buffer itself starts with the command byte (0x82/0x84).
        /// For the Apple Silicon `IOAVService` data-address convention, see:
        /// https://alinpanaitiu.com/blog/journey-to-ddc-on-m1-macs
        static let dataAddress: UInt32 = 0x51
        /// Default DDC/CI source address, used in the set-VCP checksum.
        static let sourceAddress: UInt8 = 0x51
        static let getVCPFeature: UInt8 = 0x82
        static let setVCPFeature: UInt8 = 0x84
        static let getCapabilities: UInt8 = 0xF3
        static let getVCPReplyOpcode: UInt8 = 0x88
        static let inputSourceVCP: UInt8 = 0x60
        static let powerModeVCP: UInt8 = 0xD6
        static let powerOnValue: UInt16 = 0x0001
        /// DDC/CI data channel on the display's I2C bus.
        static let chipAddress: UInt32 = 0x37
        /// Full VCP 0x60 get reply: address, opcode, result, length, VCP,
        /// type, max (2 bytes), current (2 bytes), checksum.
        static let replyLength = 12
    }

    /// kIOReturnTimeout from IOKit, spelled out so the code does not depend on
    /// how the macro is imported by a particular SDK.
    private static let timeoutResult = Int32(bitPattern: 0xE000_02D6)
    /// An I2C transaction that has not returned in this interval is treated as
    /// a failure. DDC normally answers in well under 100 ms; a handed-off or
    /// asleep monitor can block the private call much longer.
    private static let ioTimeout: TimeInterval = 1.0

    private final class IOResultBox<T> {
        private let lock = NSLock()
        private var value: T?

        func set(_ newValue: T?) {
            lock.lock()
            value = newValue
            lock.unlock()
        }

        func get() -> T? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    /// Runs a blocking IOKit call with a deadline. The private API has no
    /// timeout of its own, and it must never hold the activation queue
    /// indefinitely.
    private func withTimeout<T>(_ seconds: TimeInterval, _ operation: @escaping () -> T) -> T? {
        let box = IOResultBox<T>()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.set(operation())
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + seconds) == .timedOut {
            return nil
        }
        return box.get()
    }

    private struct ProbeRecord {
        let capability: InputCapability
        let recordedAt: Date
    }

    private struct InputScanRecord {
        let inputs: [MonitorInput]
        let recordedAt: Date
    }

    // MARK: Configuration

    /// Successful probes are trusted briefly. Failures are never cached, so a
    /// monitor that was asleep or unplugged can be probed again right after it
    /// wakes or reconnects.
    private let probeLifetime: TimeInterval
    private let maximumReadAttempts: Int
    private let readRetryDelay: TimeInterval
    private let settleAfterWrite: TimeInterval
    private let clock: () -> Date
    private let transportProvider: ((DisplayInfo) -> DDCTransport?)?

    // MARK: State

    private let lock = NSLock()
    private var probeCache: [DisplayIdentity: ProbeRecord] = [:]
    private var inputScanCache: [DisplayIdentity: InputScanRecord] = [:]

    init(
        probeLifetime: TimeInterval = 5,
        maximumReadAttempts: Int = 3,
        readRetryDelay: TimeInterval = 0.05,
        settleAfterWrite: TimeInterval = 0.15,
        clock: @escaping () -> Date = { Date() },
        transportProvider: ((DisplayInfo) -> DDCTransport?)? = nil
    ) {
        self.probeLifetime = probeLifetime
        self.maximumReadAttempts = max(1, maximumReadAttempts)
        self.readRetryDelay = max(0, readRetryDelay)
        self.settleAfterWrite = max(0, settleAfterWrite)
        self.clock = clock
        self.transportProvider = transportProvider
    }

    // MARK: - MonitorInputServicing

    @discardableResult
    func wakeDisplay(_ display: DisplayInfo) -> Bool {
        guard !display.identity.isBuiltIn else { return false }

        lock.lock()
        defer { lock.unlock() }

        guard let transport = try? makeTransport(for: display) else {
            return false
        }

        let request = Self.setVCPRequest(vcp: Frame.powerModeVCP, value: Frame.powerOnValue)
        return writeTwice(request, transport: transport) == KERN_SUCCESS
    }

    /// Reads the monitor's capability string (DDC/CI command 0xF3) and extracts
    /// the values it advertises for VCP 0x60. Unverified on hardware: monitors
    /// are free to omit the capability string, in which case the caller keeps
    /// showing the common presets.
    func supportedInputs(for display: DisplayInfo) -> [MonitorInput]? {
        guard !display.identity.isBuiltIn else { return nil }

        lock.lock()
        defer { lock.unlock() }

        if let cached = inputScanCache[display.identity],
           clock().timeIntervalSince(cached.recordedAt) < probeLifetime {
            return cached.inputs
        }

        guard transportProvider != nil || IOAVLibrary.shared != nil, let transport = try? makeTransport(for: display),
              let text = readCapabilities(transport: transport) else { return nil }

        let codes = DDCCapabilityParser.inputCodes(from: text)
        guard !codes.isEmpty else { return nil }

        let inputs = codes.map { code in
            MonitorInput(code: code, name: MonitorInput.named(code)?.name ?? String(format: "Input 0x%02X", code))
        }
        inputScanCache[display.identity] = InputScanRecord(inputs: inputs, recordedAt: clock())
        return inputs
    }

    func capability(for display: DisplayInfo) -> InputCapability {
        // Built-in panels have no physical source selector. This is a fact
        // about the hardware, not an inference from a failed DDC read.
        guard !display.identity.isBuiltIn else {
            return .unsupported(reason: "Built-in displays do not expose a switchable external input.")
        }

        lock.lock()
        defer { lock.unlock() }

        if let cached = probeCache[display.identity],
           clock().timeIntervalSince(cached.recordedAt) < probeLifetime {
            return cached.capability
        }

        guard transportProvider != nil || IOAVLibrary.shared != nil else {
            return .unsupported(reason: IOAVLibrary.unavailableReason)
        }

        let transport: DDCTransport
        do {
            transport = try makeTransport(for: display)
        } catch let error as InputServiceError {
            // The path does not currently exist. Do not cache: it may return
            // after the monitor wakes or the cable is reconnected.
            return .unsupported(reason: error.localizedDescription)
        } catch {
            return .unsupported(reason: error.localizedDescription)
        }

        do {
            _ = try readCurrentInput(transport: transport, displayName: display.displayName)
            let capability = InputCapability.supported
            probeCache[display.identity] = ProbeRecord(capability: capability, recordedAt: clock())
            return capability
        } catch let error as InputServiceError {
            // A monitor that does not answer does not prove that it lacks
            // input switching; record the path as unverified and try again
            // on the next call instead of poisoning the cache.
            return .unverified(reason: error.localizedDescription)
        } catch {
            return .unverified(reason: error.localizedDescription)
        }
    }

    func readInput(for display: DisplayInfo) throws -> MonitorInput {
        guard !display.identity.isBuiltIn else {
            throw InputServiceError.unsupported("Built-in displays do not expose a switchable external input.")
        }

        lock.lock()
        defer { lock.unlock() }

        guard transportProvider != nil || IOAVLibrary.shared != nil else {
            throw InputServiceError.unsupported(IOAVLibrary.unavailableReason)
        }

        let transport = try makeTransport(for: display)
        let input = try readCurrentInput(transport: transport, displayName: display.displayName)
        probeCache[display.identity] = ProbeRecord(capability: .supported, recordedAt: clock())
        return input
    }

    @discardableResult
    func setInput(_ input: MonitorInput, for display: DisplayInfo) throws -> InputWriteOutcome {
        guard !display.identity.isBuiltIn else {
            throw InputServiceError.unsupported("Built-in displays do not expose a switchable external input.")
        }

        lock.lock()
        defer { lock.unlock() }

        guard transportProvider != nil || IOAVLibrary.shared != nil else {
            throw InputServiceError.unsupported(IOAVLibrary.unavailableReason)
        }

        // Resolve the service for this write, not from an earlier probe. The
        // target must still be reachable immediately before the command.
        let transport = try makeTransport(for: display)

        let request = Self.setInputRequest(code: input.code)
        let writeResult = writeTwice(request, transport: transport)
        guard writeResult == KERN_SUCCESS else {
            // Deliberately not retried. A timeout can mean the monitor
            // switched even though the call failed.
            throw commandError(writeResult, action: "Switch \(display.displayName) to \(input.name)")
        }

        // Give the monitor time to apply the change before reading back.
        if settleAfterWrite > 0 {
            Thread.sleep(forTimeInterval: settleAfterWrite)
        }

        let observed: MonitorInput
        do {
            observed = try readCurrentInput(transport: transport, displayName: display.displayName)
        } catch {
            // A hand-off switches the monitor to another computer, which often
            // removes the DDC path. The acknowledged write is the best evidence
            // available; report it as unconfirmed rather than rolling it back.
            probeCache[display.identity] = ProbeRecord(capability: .supported, recordedAt: clock())
            return .unconfirmed("The monitor accepted the command but could not confirm the new input.")
        }

        guard observed.code == input.code else {
            throw InputServiceError.outcomeUnverified(
                "\(display.displayName) reports \(observed.name) after the command for \(input.name)."
            )
        }

        probeCache[display.identity] = ProbeRecord(capability: .supported, recordedAt: clock())
        return .confirmed
    }

    // MARK: - Service resolution

    private func makeService(for display: DisplayInfo, using library: IOAVLibrary) throws -> IOAVServiceHandle {
        // Intel Macs and older releases expose the display's IOKit service
        // directly. On Apple Silicon this now returns 0, so fall back to
        // matching the display's IORegistry location against a
        // DCPAVServiceProxy, following MonitorControl's approach.
        if let displayIOServicePort = CGDisplayServiceResolver.displayIOServicePort {
            let port = displayIOServicePort(display.liveID)
            if port != 0 {
                defer { _ = IOObjectRelease(port) }
                if let pointer = library.createWithService(nil, port) {
                    return IOAVServiceHandle(pointer: pointer)
                }
            }
        }

        if let proxy = Self.serviceProxy(for: display.liveID) {
            defer { _ = IOObjectRelease(proxy) }
            if let pointer = library.createWithService(nil, proxy) {
                return IOAVServiceHandle(pointer: pointer)
            }
        }

        throw InputServiceError.unavailable(
            "No DDC/CI display service was found for \(display.displayName)."
        )
    }

    /// Finds the `DCPAVServiceProxy` that belongs to a display by comparing
    /// the port index in `IODisplayLocation` (`dispext0`, `disp0`) with the
    /// proxy's registry path (`dcpext0`, `disp0`).
    private static func serviceProxy(for displayID: CGDirectDisplayID) -> io_service_t? {
        guard let location = CoreDisplayInfo.location(for: displayID) else { return nil }

        let index: Int?
        let wantExternal: Bool
        if let range = location.range(of: #"dispext(\d+)"#, options: .regularExpression) {
            index = Int(location[range].dropFirst("dispext".count))
            wantExternal = true
        } else if let range = location.range(of: #"disp(\d+)"#, options: .regularExpression) {
            index = Int(location[range].dropFirst("disp".count))
            wantExternal = false
        } else {
            return nil
        }
        guard let index else { return nil }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("DCPAVServiceProxy"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            let path = registryPath(of: service)
            let locationName = locationProperty(of: service)
            let matchesLocation = wantExternal
                ? (locationName == "External" && (path.contains("ext\(index)@") || path.contains("ext\(index):")))
                : (locationName == "Embedded" && (path.contains("disp\(index):") || path.contains("disp\(index)@")))
            if matchesLocation {
                return service
            }
            IOObjectRelease(service)
        }
        return nil
    }

    private static func registryPath(of service: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 2048)
        guard IORegistryEntryGetPath(service, kIOServicePlane, &buffer) == KERN_SUCCESS else {
            return ""
        }
        return String(cString: buffer)
    }

    private static func locationProperty(of service: io_registry_entry_t) -> String? {
        let value = IORegistryEntryCreateCFProperty(
            service,
            "Location" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
        return value as? String
    }

    // MARK: - DDC transactions

    /// Returns an injectable transport in tests, or an IOAVService-backed one
    /// in the app. A nil provider result means the path is unsupported.
    private func makeTransport(for display: DisplayInfo) throws -> DDCTransport {
        if let transportProvider {
            guard let transport = transportProvider(display) else {
                throw InputServiceError.unsupported("No DDC/CI transport for \(display.displayName).")
            }
            return transport
        }

        guard let library = IOAVLibrary.shared else {
            throw InputServiceError.unsupported(IOAVLibrary.unavailableReason)
        }
        let service = try makeService(for: display, using: library)
        return DDCTransport(
            write: { [service] bytes, chip, offset in
                var buffer = bytes
                let count = UInt32(buffer.count)
                return buffer.withUnsafeMutableBytes { raw -> Int32 in
                    guard let baseAddress = raw.baseAddress else { return -1 }
                    return library.writeI2C(
                        service.pointer,
                        chip,
                        offset,
                        UnsafeMutableRawPointer(mutating: baseAddress),
                        count
                    )
                }
            },
            read: { [service] length, chip, offset in
                var reply = [UInt8](repeating: 0, count: length)
                let result = reply.withUnsafeMutableBytes { raw -> Int32 in
                    guard let baseAddress = raw.baseAddress else { return -1 }
                    return library.readI2C(
                        service.pointer,
                        chip,
                        offset,
                        baseAddress,
                        UInt32(length)
                    )
                }
                return (reply, result)
            }
        )
    }

    /// Sends a Get VCP 0x60 request and parses the reply. Retries a bounded
    /// number of times with short pauses. Never throws `.unsupported`: a read
    /// failure says nothing about whether writing is supported.
    private func readCurrentInput(
        transport: DDCTransport,
        displayName: String
    ) throws -> MonitorInput {
        var lastProblem = "no reply"

        for attempt in 1 ... maximumReadAttempts {
            if attempt > 1, readRetryDelay > 0 {
                Thread.sleep(forTimeInterval: readRetryDelay)
            }

            let request = Self.inputRequest()
            // DDC/CI transactions are written twice, as MonitorControl does;
            // a single write is often ignored.
            let writeResult = writeTwice(request, transport: transport)
            guard writeResult == KERN_SUCCESS else {
                lastProblem = "request write failed (\(Self.hex(writeResult)))"
                continue
            }

            // Monitors are slow to answer reads; wait before fetching.
            if readRetryDelay > 0 {
                Thread.sleep(forTimeInterval: readRetryDelay)
            }

            let (reply, readResult) = readReply(transport: transport)
            guard readResult == KERN_SUCCESS else {
                lastProblem = "reply read failed (\(Self.hex(readResult)))"
                continue
            }

            if let code = DDCReplyParser.inputCode(from: reply) {
                let name = MonitorInput.named(code)?.name ?? "Input \(code)"
                return MonitorInput(code: code, name: name)
            } else {
                lastProblem = "reply did not describe VCP 0x60"
            }
        }

        throw InputServiceError.unreadable(
            "\(displayName) did not return a valid input-source reply after \(maximumReadAttempts) attempt(s): \(lastProblem)"
        )
    }

    private func write(_ bytes: [UInt8], transport: DDCTransport) -> Int32 {
        let result: Int32? = withTimeout(Self.ioTimeout) {
            transport.write(bytes, Frame.chipAddress, Frame.dataAddress)
        }
        return result ?? Self.timeoutResult
    }

    /// DDC/CI requests are sent twice, with a short pause, matching
    /// MonitorControl's write cycle. Monitors frequently drop the first
    /// transaction.
    private func writeTwice(_ bytes: [UInt8], transport: DDCTransport) -> Int32 {
        var lastResult = Int32(KERN_SUCCESS)
        for _ in 0 ..< 2 {
            if readRetryDelay > 0 {
                Thread.sleep(forTimeInterval: readRetryDelay)
            }
            lastResult = write(bytes, transport: transport)
            if lastResult != KERN_SUCCESS {
                return lastResult
            }
        }
        return lastResult
    }

    private func readReply(transport: DDCTransport) -> (bytes: [UInt8], result: Int32) {
        read(length: Frame.replyLength, offset: Frame.dataAddress, transport: transport)
    }

    private func read(
        length: Int,
        offset: UInt32,
        transport: DDCTransport
    ) -> (bytes: [UInt8], result: Int32) {
        let outcome: (bytes: [UInt8], result: Int32)? = withTimeout(Self.ioTimeout) {
            transport.read(length, Frame.chipAddress, offset)
        }
        return outcome ?? ([UInt8](repeating: 0, count: length), Self.timeoutResult)
    }

    /// Requests the DDC/CI capability string and reads it.
    /// Returns nil when the monitor does not answer or the text is unusable.
    private func readCapabilities(transport: DDCTransport) -> String? {
        var request: [UInt8] = [Frame.getCapabilities]
        request.append(Self.readChecksum(for: request))
        guard writeTwice(request, transport: transport) == KERN_SUCCESS else {
            return nil
        }
        if readRetryDelay > 0 {
            Thread.sleep(forTimeInterval: readRetryDelay)
        }

        let (buffer, result) = read(length: 64, offset: Frame.dataAddress, transport: transport)
        guard result == KERN_SUCCESS else { return nil }

        let printable = buffer.filter { $0 >= 0x20 && $0 < 0x7F }
        guard let text = String(bytes: printable, encoding: .ascii),
              text.range(of: "vcp(", options: .caseInsensitive) != nil
        else {
            return nil
        }
        return text
    }

    // MARK: - Framing

    private static func inputRequest() -> [UInt8] {
        var bytes: [UInt8] = [
            Frame.getVCPFeature,
            0x01,
            Frame.inputSourceVCP,
        ]
        bytes.append(readChecksum(for: bytes))
        return bytes
    }

    private static func setInputRequest(code: UInt16) -> [UInt8] {
        setVCPRequest(vcp: Frame.inputSourceVCP, value: code)
    }

    private static func setVCPRequest(vcp: UInt8, value: UInt16) -> [UInt8] {
        var bytes: [UInt8] = [
            Frame.setVCPFeature,
            0x03,
            vcp,
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
        bytes.append(writeChecksum(for: bytes))
        return bytes
    }

    /// Read requests use the monitor address as the seed and omit the host
    /// address from the buffer.
    private static func readChecksum(for bytes: [UInt8]) -> UInt8 {
        bytes.reduce(Frame.replyAddress) { $0 ^ $1 }
    }

    /// Write requests include both the monitor and host addresses, matching
    /// the framing monitors accept for set-VCP.
    private static func writeChecksum(for bytes: [UInt8]) -> UInt8 {
        bytes.reduce(Frame.replyAddress ^ Frame.sourceAddress) { $0 ^ $1 }
    }

    // MARK: - Error mapping

    private func commandError(_ result: Int32, action: String) -> InputServiceError {
        if result == Self.timeoutResult {
            return .outcomeUnverified(
                "\(action) timed out. The monitor may or may not have switched; it will not be retried automatically."
            )
        }
        return .commandFailed("\(action) failed with IOKit error \(Self.hex(result)).")
    }

    private static func hex(_ value: Int32) -> String {
        "0x" + String(UInt32(bitPattern: value), radix: 16, uppercase: true)
    }

    private static func hex(_ value: UInt8) -> String {
        "0x" + String(value, radix: 16, uppercase: true)
    }
}

/// Parses the DDC/CI Get VCP reply, following MonitorControl's framing.
///
/// Reply layout: `6E 88 result 00 VCP type max(2) current(2) checksum`. The
/// input-source value is the single byte at index 9; monitors return the same
/// value in index 8 for non-continuous VCPs, but brightness and other
/// continuous controls prove index 9 is the current value.
enum DDCReplyParser {
    static func inputCode(from reply: [UInt8]) -> UInt16? {
        guard reply.count >= 10,
              reply[0] == 0x6E,
              reply[1] == 0x88,
              reply[4] == 0x60
        else {
            return nil
        }
        return UInt16(reply[9])
    }
}

/// Locates `CoreDisplay_DisplayCreateInfoDictionary`, the private entry point
/// MonitorControl uses to map a display ID to its IORegistry location.
private enum CoreDisplayInfo {
    typealias InfoFunction = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    private static let function: InfoFunction? = {
        let handle = dlopen(
            "/System/Library/PrivateFrameworks/CoreDisplay.framework/Versions/A/CoreDisplay",
            RTLD_LAZY
        )
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = handle.flatMap({ dlsym($0, "CoreDisplay_DisplayCreateInfoDictionary") })
            ?? defaultHandle.flatMap({ dlsym($0, "CoreDisplay_DisplayCreateInfoDictionary") })
        else {
            return nil
        }
        return unsafeBitCast(symbol, to: InfoFunction.self)
    }()

    static func location(for displayID: CGDirectDisplayID) -> String? {
        guard let function,
              let info = function(displayID)?.takeRetainedValue() as? [String: Any]
        else {
            return nil
        }
        return info["IODisplayLocation"] as? String
    }
}

/// Parses the `vcp(60(...))` portion of a DDC/CI capability string.
///
/// Monitors are inconsistent about whitespace and case, and some prepend other
/// capability blocks, so this only requires the `vcp(` block and the nested
/// `60(` token to be present.
enum DDCCapabilityParser {
    static func inputCodes(from capabilities: String) -> [UInt16] {
        let lowered = capabilities.lowercased()
        guard let vcpStart = lowered.range(of: "vcp(") else { return [] }
        let afterVCP = lowered[vcpStart.upperBound...]
        guard let token = afterVCP.range(of: "60(") else { return [] }

        var codes: [UInt16] = []
        var current = ""
        var depth = 1

        for character in afterVCP[token.upperBound...] {
            if character == "(" {
                depth += 1
                continue
            }
            if character == ")" {
                depth -= 1
                if depth == 0 { break }
                continue
            }
            guard depth == 1 else { continue }
            if character == " " || character == "," {
                appendCode(current, to: &codes)
                current = ""
            } else {
                current.append(character)
            }
        }
        appendCode(current, to: &codes)

        var seen = Set<UInt16>()
        return codes.filter { seen.insert($0).inserted }
    }

    private static func appendCode(_ token: String, to codes: inout [UInt16]) {
        var text = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("0x") || text.hasPrefix("0X") {
            text = String(text.dropFirst(2))
        }
        guard let code = UInt16(text, radix: 16), code > 0 else { return }
        codes.append(code)
    }
}
