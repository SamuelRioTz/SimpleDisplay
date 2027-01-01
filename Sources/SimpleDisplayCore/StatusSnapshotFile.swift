import Darwin
import Foundation

/// Writes the `status` snapshot to a fixed path that remote controllers read.
///
/// The path lives in the shared, world-writable `/tmp` directory, so the write
/// must not trust whatever is already there: a local attacker can pre-create
/// the path as a symlink and have the app (running as the user) truncate and
/// overwrite an arbitrary file. Opening with `O_NOFOLLOW` refuses symlinks, and
/// `0600` keeps the snapshot (display names, resolutions, layout) private to
/// the user instead of world-readable.
public enum StatusSnapshotFile {
    /// Fixed path documented for SSH/remote controllers.
    public static let defaultPath = "/tmp/simpledisplay-status.json"

    /// Atomically-ish replaces the snapshot at `path`, refusing to follow
    /// symlinks and restricting permissions to the owner.
    public static func write(_ data: Data, to path: String = defaultPath) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }

        // An existing file may predate the 0600 rule; tighten it too.
        _ = fchmod(fd, 0o600)

        try data.withUnsafeBytes { buffer in
            guard var base = buffer.baseAddress else { return }
            var remaining = buffer.count
            while remaining > 0 {
                let written = Darwin.write(fd, base, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                base = base.advanced(by: written)
                remaining -= written
            }
        }
    }
}
