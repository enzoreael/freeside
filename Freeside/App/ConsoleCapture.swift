import Foundation
import Darwin

/// Splits the process stdout/stderr stream into lines for the in-app console.
nonisolated final class ConsoleCapture: @unchecked Sendable {
    static let shared = ConsoleCapture()

    private let lock = NSLock()
    private var buffer = Data()
    private var source: DispatchSourceRead?
    private var savedOut: Int32 = -1
    private var savedErr: Int32 = -1
    private var lineHandler: (@Sendable (String) -> Void)?

    func setHandler(_ handler: @escaping @Sendable (String) -> Void) {
        lock.lock()
        lineHandler = handler
        lock.unlock()
    }

    func start() {
        lock.lock()
        if source != nil {
            lock.unlock()
            return
        }
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else {
            lock.unlock()
            return
        }
        signal(SIGPIPE, SIG_IGN)
        savedOut = dup(STDOUT_FILENO)
        savedErr = dup(STDERR_FILENO)
        dup2(fds[1], STDOUT_FILENO)
        dup2(fds[1], STDERR_FILENO)
        close(fds[1])
        setvbuf(stdout, nil, _IONBF, 0)
        setvbuf(stderr, nil, _IONBF, 0)

        let readFD = fds[0]
        let src = DispatchSource.makeReadSource(
            fileDescriptor: readFD,
            queue: DispatchQueue(label: "com.freeside.console", qos: .utility)
        )
        src.setEventHandler { [weak self] in
            guard let self else { return }
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = read(readFD, &bytes, bytes.count)
            if count > 0 { self.consume(bytes, count) }
        }
        src.setCancelHandler { close(readFD) }
        source = src
        lock.unlock()
        src.resume()
    }

    private func consume(_ bytes: [UInt8], _ count: Int) {
        // Mirror to the original stdout so console launches keep working.
        if savedOut >= 0 {
            bytes.withUnsafeBytes { raw in
                _ = write(savedOut, raw.baseAddress, count)
            }
        }
        let chunk = Data(bytes[0..<count])
        lock.lock()
        buffer.append(chunk)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            if let text = String(data: lineData, encoding: .utf8) {
                lines.append(text.hasSuffix("\r") ? String(text.dropLast()) : text)
            }
        }
        if buffer.count > 65536 { buffer.removeAll(keepingCapacity: true) }
        let handler = lineHandler
        lock.unlock()

        for line in lines where !line.isEmpty {
            handler?(line)
        }
    }
}
