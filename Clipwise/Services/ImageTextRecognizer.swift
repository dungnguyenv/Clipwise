import Foundation

enum RecognitionOutcome: Equatable {
    /// Empty when the image holds no text.
    case text(String)
    /// Not an image that can be decoded, or too small to hold text; trying again cannot
    /// help. Vision was not run, so this says nothing about whether its model is ready.
    case unreadableImage
    case failed
    case timedOut
}

protocol ImageTextRecognizing: AnyObject, Sendable {
    func recognize(_ imageData: Data, timeout: TimeInterval) async -> RecognitionOutcome
    /// Terminates a running helper; no-op when idle.
    func cancel()
}

/// Runs the bundled `ClipwiseOCR` helper once per image. Call it for one image at a time:
/// `cancel()` only knows about the most recent one.
final class HelperImageTextRecognizer: ImageTextRecognizing, @unchecked Sendable {
    private let executableURL: URL?
    private let arguments: [String]

    private let lock = NSLock()
    private var current: HelperRun?

    init(
        executableURL: URL? = Bundle.main.url(forAuxiliaryExecutable: "ClipwiseOCR"),
        arguments: [String] = []
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
    }

    func recognize(_ imageData: Data, timeout: TimeInterval) async -> RecognitionOutcome {
        guard let executableURL else {
            NSLog("[Clipwise] ClipwiseOCR is missing from the app bundle")
            return .failed
        }
        let run = HelperRun(executableURL: executableURL, arguments: arguments)
        lock.withLock { current = run }
        // `HelperRun.outcome` blocks, so it gets a dispatch thread rather than one of
        // Swift concurrency's few.
        let outcome = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: run.outcome(for: imageData, timeout: timeout))
            }
        }
        lock.withLock { if current === run { current = nil } }
        return outcome
    }

    func cancel() {
        lock.withLock { current }?.cancel()
    }
}

/// One launch of the helper.
private final class HelperRun: @unchecked Sendable {
    private static let killDelay: TimeInterval = 2

    private let process = Process()
    private let stdin = Pipe()
    private let stdout = Pipe()
    private let exited = DispatchSemaphore(value: 0)

    /// Guards the two flags, so a cancel that lands before the launch prevents it.
    private let lock = NSLock()
    private var isCancelled = false
    private var isLaunched = false

    init(executableURL: URL, arguments: [String]) {
        process.executableURL = executableURL
        process.arguments = arguments
        // Not `.background`, which makes recognition 5–30 times slower.
        process.qualityOfService = .utility
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [exited] _ in exited.signal() }
    }

    func outcome(for imageData: Data, timeout: TimeInterval) -> RecognitionOutcome {
        // The helper can die mid-write. Without this the write raises SIGPIPE, which
        // kills the app; with it, the write throws.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        guard launch() else { return .failed }

        // An image is far larger than a pipe's buffer, so feeding the helper and
        // draining it must overlap or both sides can block for good.
        DispatchQueue.global(qos: .utility).async { [stdin] in
            try? stdin.fileHandleForWriting.write(contentsOf: imageData)
            try? stdin.fileHandleForWriting.close()
        }
        let output = OutputBox()
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async { [stdout] in
            output.data = (try? stdout.fileHandleForReading.readToEnd()) ?? nil
            drained.signal()
        }

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            terminate()
            exited.wait()
            return .timedOut
        }
        drained.wait()

        guard process.terminationReason == .exit else { return .failed }
        switch process.terminationStatus {
        case 0:
            guard let data = output.data,
                  let response = try? JSONDecoder().decode(OCRResponse.self, from: data)
            else { return .failed }
            return .text(response.text)
        case OCRExitCode.unreadableImage:
            return .unreadableImage
        default:
            return .failed
        }
    }

    func cancel() {
        let running = lock.withLock {
            isCancelled = true
            return isLaunched
        }
        if running { terminate() }
    }

    private func launch() -> Bool {
        lock.withLock {
            guard !isCancelled else { return false }
            do {
                try process.run()
                isLaunched = true
                return true
            } catch {
                NSLog("[Clipwise] Could not launch ClipwiseOCR: \(error)")
                return false
            }
        }
    }

    /// SIGTERM, then SIGKILL if that was ignored. Does not wait.
    private func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.killDelay) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}

/// Written by the reading thread before it signals, read after waiting for that signal.
private final class OutputBox: @unchecked Sendable {
    var data: Data?
}
