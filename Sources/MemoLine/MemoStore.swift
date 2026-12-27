import Darwin
import Foundation

struct MemoStore {
    enum StoreError: LocalizedError {
        case notRegularFile
        case duplicateIDs
        case staleSnapshot

        var errorDescription: String? {
            switch self {
            case .notRegularFile: return "Expected a regular file."
            case .duplicateIDs: return "The memo store contains duplicate IDs."
            case .staleSnapshot: return "The memo store changed on disk."
            }
        }
    }

    let url: URL

    func load() throws -> (memos: [Memo], snapshot: Data?) {
        guard let data = try read() else { return ([], nil) }
        let memos = try JSONDecoder().decode([Memo].self, from: data)
        guard Set(memos.map(\.id)).count == memos.count else {
            throw StoreError.duplicateIDs
        }
        return (memos, data)
    }

    func save(_ memos: [Memo], replacing snapshot: Data?) throws -> Data {
        let data = try JSONEncoder().encode(memos)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)

        // Keep the lock file in place so atomic replacement of the JSON never
        // changes which inode the writers lock.
        let lockURL = url.appendingPathExtension("lock")
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK,
                              S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw posixError(errno) }
        defer { close(descriptor) }
        try requireRegularFile(descriptor)
        while flock(descriptor, LOCK_EX) == -1 {
            let code = errno
            if code != EINTR { throw posixError(code) }
        }

        // Compare the exact bytes from the last successful load or save.
        // A missing file is distinct from an existing empty or invalid file.
        guard try read() == snapshot else { throw StoreError.staleSnapshot }
        try data.write(to: url, options: .atomic)
        return data
    }

    private func read() throws -> Data? {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw posixError(code)
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        try requireRegularFile(descriptor)
        return try file.readToEnd() ?? Data()
    }

    private func requireRegularFile(_ descriptor: Int32) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw posixError(errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw StoreError.notRegularFile }
    }

    private func posixError(_ code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
}
