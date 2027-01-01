import Darwin
import Foundation

/// Writes the `status` snapshot to a fixed path that remote controllers read.
///
/// The path lives in the shared, world-writable `/tmp` directory, so the write
/// must not trust whatever is already there: another local user can pre-create
/// it as a symlink or a hard link to have the app (running as the user)
/// overwrite one of the user's files, as a FIFO to hang it, or as their own
/// file to receive the snapshot. Only a regular, singly linked file owned by
/// the user is written, and `0600` keeps the snapshot (display names,
/// resolutions, layout) private to the user.
public enum StatusSnapshotFile {
    /// Fixed path documented for SSH/remote controllers.
    public static let defaultPath = "/tmp/simpledisplay-status.json"

    /// Replaces the contents of the snapshot at `path`, which must be absent or
    /// a regular file with a single link owned by `owner`.
    ///
    /// Throws a `POSIXError` without modifying anything if the file is refused,
    /// or if it cannot be opened, restricted to `0600`, truncated or written.
    public static func write(
        _ data: Data, to path: String = defaultPath, ownedBy owner: uid_t = geteuid()
    ) throws {
        // No O_TRUNC: nothing may change before the file is vetted.
        // O_NONBLOCK: opening a FIFO must not hang the caller.
        let fd = open(path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw lastError() }
        defer { close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0 else { throw lastError() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == owner, info.st_nlink == 1 else {
            throw POSIXError(.EPERM)
        }
        // An existing file may predate the 0600 rule; tighten it too.
        guard fchmod(fd, 0o600) == 0, ftruncate(fd, 0) == 0 else { throw lastError() }

        try data.withUnsafeBytes { buffer in
            guard var base = buffer.baseAddress else { return }
            var remaining = buffer.count
            while remaining > 0 {
                let written = Darwin.write(fd, base, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw lastError()
                }
                base = base.advanced(by: written)
                remaining -= written
            }
        }
    }

    private static func lastError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
