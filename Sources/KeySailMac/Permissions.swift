import ApplicationServices
import CoreGraphics

public struct PermissionSnapshot: Sendable, Equatable {
    public let accessibility: Bool
    public let inputMonitoring: Bool

    /// A read-only check. No prompt, no event tap, no system settings changes.
    public static func current() -> Self {
        Self(accessibility: AXIsProcessTrusted(), inputMonitoring: CGPreflightListenEventAccess())
    }
}
