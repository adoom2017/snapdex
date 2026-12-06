import AppKit
import Foundation

public enum FullDiskAccessStatus: Equatable, Sendable {
    case granted
    case restricted
}

/// Checks Full Disk Access status using standard user-directory readability probes
/// (never touching private TCC databases) and handles System Settings redirection.
@MainActor
public final class PermissionManager {
    public init() {}

    /// Probes protected user directories (`~/Library/Safari`, `~/Library/Mail`, `~/Library/Messages`)
    /// that exist on disk. If any existing protected directory is readable, FDA is granted.
    public func checkFullDiskAccess() -> FullDiskAccessStatus {
        let home = NSHomeDirectory()
        let protectedCandidates = [
            "\(home)/Library/Safari",
            "\(home)/Library/Mail",
            "\(home)/Library/Messages",
            "\(home)/Library/Application Support/MobileSync"
        ]

        let fm = FileManager.default
        var testedAny = false

        for path in protectedCandidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                testedAny = true
                do {
                    _ = try fm.contentsOfDirectory(atPath: path)
                    return .granted
                } catch {
                    continue
                }
            }
        }

        // If none of those standard folders exist (e.g. fresh CI/VM account),
        // fallback to checking home directory readability.
        if !testedAny {
            return fm.isReadableFile(atPath: home) ? .granted : .restricted
        }
        return .restricted
    }

    public func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
