import Foundation
import QencCore

/// 加密核心的错误。文字直接给用户看。
enum CoreError: String, LocalizedError {
    case canceled = "CANCELED"
    case exists = "DESTINATION_EXISTS"
    case noSpace = "NO_SPACE"
    case invalidKey = "INVALID_KEY"
    case decryption = "DECRYPTION_FAILED"
    case unsafePath = "UNSAFE_PATH"
    case busy = "FILE_BUSY"
    case notFound = "NOT_FOUND"
    case access = "ACCESS_DENIED"
    case io = "IO_ERROR"

    var errorDescription: String? {
        switch self {
        case .canceled: return "已取消"
        case .exists: return "同名文件已存在"
        case .noSpace: return "储存空间不够"
        case .invalidKey: return "密钥文件无效"
        case .decryption: return "解不开：文件损坏，或不是 QENC 加密的"
        case .unsafePath: return "这个位置不能安全存放，换个文件夹再试"
        case .busy: return "文件正被占用"
        case .notFound: return "找不到文件"
        case .access: return "没有权限读写"
        case .io: return "读写失败"
        }
    }
}

/// 一组密钥：总指纹和三把密钥各自的编号。
struct KeySet: Equatable, Hashable, Codable {
    let fingerprint: String
    let ids: [String]
}

/// Go 写的加密核心。算法和文件格式都在那边，这里只负责调用。
enum Core {
    private static func take(_ raw: UnsafeMutablePointer<CChar>?) throws -> [String] {
        guard let raw else { throw CoreError.io }
        defer { qenc_free(raw) }
        var lines = String(cString: raw).components(separatedBy: "\n")
        let code = lines.removeFirst()
        guard code == "OK" else { throw CoreError(rawValue: code) ?? .io }
        return lines
    }

    private static func withPath<T>(_ url: URL, _ body: (UnsafeMutablePointer<CChar>) throws -> T) throws -> T {
        guard let copy = strdup(url.path) else { throw CoreError.io }
        defer { free(copy) }
        return try body(copy)
    }

    private static func keySet(_ lines: [String]) throws -> KeySet {
        guard lines.count == 4 else { throw CoreError.io }
        return KeySet(fingerprint: lines[0], ids: Array(lines[1...]))
    }

    static func publicInfo(_ url: URL) throws -> KeySet {
        try keySet(withPath(url) { try take(qenc_public_info($0)) })
    }

    /// 密文开头写着它属于哪组密钥（只作提示，解密时核心会完整校验）。
    static func cipherInfo(_ url: URL) throws -> KeySet {
        try keySet(withPath(url) { try take(qenc_cipher_info($0)) })
    }

    static func privateID(_ url: URL) throws -> String {
        guard let id = try withPath(url, { try take(qenc_private_info($0)) }).first else { throw CoreError.io }
        return id
    }

    static func workspace(in parent: URL) throws -> URL {
        guard let path = try withPath(parent, { try take(qenc_workspace($0)) }).first else { throw CoreError.io }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func makeDirectories(_ url: URL) throws {
        _ = try withPath(url) { try take(qenc_make_dirs($0)) }
    }

    /// 可取消、可查询进度的操作。
    final class Task: @unchecked Sendable {
        private let handle = qenc_task_new()

        deinit { qenc_task_free(handle) }

        func cancel() { qenc_task_cancel(handle) }

        var progress: (done: Int64, total: Int64) {
            var done: Int64 = 0
            var total: Int64 = 0
            qenc_task_progress(handle, &done, &total)
            return (done, total)
        }

        func generate(in parent: URL) throws -> URL {
            guard let path = try Core.withPath(parent, { try Core.take(qenc_generate(handle, $0)) }).first else {
                throw CoreError.io
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }

        func encrypt(_ source: URL, to target: URL, publicKey: URL) throws {
            try Core.withPath(source) { s in
                try Core.withPath(target) { t in
                    try Core.withPath(publicKey) { p in _ = try Core.take(qenc_encrypt(handle, s, t, p)) }
                }
            }
        }

        func decrypt(_ source: URL, to target: URL, keys: [URL]) throws {
            guard (2...3).contains(keys.count) else { throw CoreError.invalidKey }
            let third = strdup(keys.count == 3 ? keys[2].path : "")
            defer { free(third) }
            try Core.withPath(source) { s in
                try Core.withPath(target) { t in
                    try Core.withPath(keys[0]) { a in
                        try Core.withPath(keys[1]) { b in
                            _ = try Core.take(qenc_decrypt(handle, s, t, a, b, third))
                        }
                    }
                }
            }
        }

        func publish(_ source: URL, to target: URL) throws {
            try Core.withPath(source) { s in
                try Core.withPath(target) { t in _ = try Core.take(qenc_publish(handle, s, t)) }
            }
        }
    }
}
