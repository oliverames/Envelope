#if !SWIFT_PACKAGE
    import Foundation

    private final class BundleToken {}

    extension Bundle {
        /// Swift Package Manager generates this for the package; the Xcode project needs its own.
        static let module = Bundle(for: BundleToken.self)
    }
#endif
