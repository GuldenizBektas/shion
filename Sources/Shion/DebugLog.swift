import Foundation

/// Opt-in diagnostics written to ~/.shion/debug.log. Off by default because lines can contain
/// session titles. Enable with: defaults write com.shion.mascot debugLog -bool true
enum DebugLog {
    static let enabled = UserDefaults.standard.bool(forKey: "debugLog")
    private static let path = (Paths.dir as NSString).appendingPathComponent("debug.log")
    private static let queue = DispatchQueue(label: "shion.debuglog")

    static func write(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        let line = "\(Date()) \(message())\n"
        queue.async {
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                h.closeFile()
            } else {
                try? line.write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
    }
}
