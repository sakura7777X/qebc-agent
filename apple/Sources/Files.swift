import Darwin
import Foundation

/// 访问用户选定的文件：沙盒授权、iCloud 协调、真实路径。
enum Files {
    /// 授权在整个操作期间有效。App 自己目录里的文件返回 false 属于正常情况。
    static func withAccess<T>(_ urls: [URL], _ body: () throws -> T) rethrows -> T {
        let started = urls.filter { begin($0) }
        defer { started.reversed().forEach { end($0) } }
        return try body()
    }

    /// 测试会换掉这两个，用来模拟「没授权就打不开」的外部文件夹。
    static var begin: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
    static var end: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }

    /// 核心拒绝带符号链接的路径，而系统给出的 /var 就是链接，所以先换成真实路径。
    static func physical(_ url: URL) throws -> URL {
        guard url.isFileURL else { throw CoreError.notFound }
        let resolved = url.withUnsafeFileSystemRepresentation { path in path.flatMap { realpath($0, nil) } }
        guard let resolved else { throw errno == EACCES || errno == EPERM ? CoreError.access : CoreError.notFound }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: url.hasDirectoryPath)
    }

    static func isLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    static func size(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return url.withUnsafeFileSystemRepresentation { $0.map { lstat($0, &info) == 0 } ?? false }
    }

    /// 读取期间保持协调，iCloud 里还没下载的文件会先下载。
    static func reading<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        try coordinate { coordinator, error, done in
            coordinator.coordinate(readingItemAt: url, options: [], error: error) { actual in
                done(Result {
                    guard !isLink(actual) else { throw CoreError.unsafePath }
                    return try body(physical(actual))
                })
            }
        }
    }

    static func writing<T>(into folder: URL, _ body: (URL) throws -> T) throws -> T {
        try coordinate { coordinator, error, done in
            coordinator.coordinate(writingItemAt: folder, options: .forMerging, error: error) { actual in
                done(Result { try body(physical(actual)) })
            }
        }
    }

    private static func coordinate<T>(
        _ run: (NSFileCoordinator, NSErrorPointer, (Result<T, Error>) -> Void) -> Void
    ) throws -> T {
        var failure: NSError?
        var value: Result<T, Error>?
        run(NSFileCoordinator(filePresenter: nil), &failure) { value = $0 }
        if let failure { throw failure }
        guard let value else { throw CoreError.io }
        return try value.get()
    }

    static func checkSpace(_ folder: URL, needs bytes: Int64) throws {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        // 有些位置报不出剩余空间；真的写满时核心仍会报错并清理。
        if let free = values?.volumeAvailableCapacityForImportantUsage, free > 0, free < bytes {
            throw CoreError.noSpace
        }
    }

    static func message(_ error: Error) -> String {
        if let core = error as? CoreError { return core.localizedDescription }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileWriteOutOfSpaceError: return CoreError.noSpace.localizedDescription
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError: return CoreError.access.localizedDescription
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return CoreError.notFound.localizedDescription
            default: break
            }
        }
        return CoreError.io.localizedDescription
    }

    /// 「程序自己的文件夹」：iPhone 上是「我的 iPhone › QENC」，Mac 上是「文稿 › QENC」。
    static var home: URL {
        #if os(iOS)
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #else
        // 沙盒里的主目录是假的，这里取真的。
        let real = getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: real, isDirectory: true).appendingPathComponent("Documents/QENC", isDirectory: true)
        #endif
    }

    /// 放公钥副本的地方。
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("QENC", isDirectory: true)
    }
}
