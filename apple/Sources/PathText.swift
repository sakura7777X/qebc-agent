import Foundation

/// 复制来的路径文字 → 文件。一行一个，只保留真实存在的。
enum PathText {
    static func parse(_ text: String) -> [URL] {
        text.components(separatedBy: .newlines).compactMap(clean).filter(Files.exists)
    }

    static func clean(_ line: String) -> URL? {
        var s = line.trimmingCharacters(in: .whitespaces)
        for (open, close) in [("\"", "\""), ("'", "'"), ("“", "”")] where s.count > 1 && s.hasPrefix(open) && s.hasSuffix(close) {
            s = String(s.dropFirst().dropLast())
        }
        if s.hasPrefix("file://") { return URL(string: s).flatMap { $0.isFileURL ? $0.standardizedFileURL : nil } }
        if s.hasPrefix("~") { s = realHome + s.dropFirst() }
        guard s.hasPrefix("/") else { return nil }
        // 从终端拖出来的路径会在空格前加反斜杠。
        let plain = URL(fileURLWithPath: s)
        if !Files.exists(plain), s.contains("\\") { return URL(fileURLWithPath: s.replacingOccurrences(of: "\\", with: "")) }
        return plain
    }

    private static var realHome: String {
        getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) } ?? NSHomeDirectory()
    }
}
