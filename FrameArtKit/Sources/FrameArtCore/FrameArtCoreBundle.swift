import Foundation

private final class FrameArtCoreBundleToken {}

extension Bundle {
    static var frameArtCoreResources: Bundle {
        #if SWIFT_PACKAGE
        .module
        #else
        Bundle(for: FrameArtCoreBundleToken.self)
        #endif
    }
}
