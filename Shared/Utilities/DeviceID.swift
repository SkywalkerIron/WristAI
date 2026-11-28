import Foundation
#if os(iOS)
import UIKit
#elseif os(watchOS)
import WatchKit
#endif

/// Stable per-install identifier used to stamp sync envelopes.
///
/// `UIDevice`/`WKInterfaceDevice` are main-actor isolated in the iOS 18 /
/// watchOS 11 SDKs, so this accessor is too. Every call site builds the app
/// container on the main actor.
public enum DeviceID {
    @MainActor
    public static var current: String {
        #if os(iOS)
        return UIDevice.current.identifierForVendor?.uuidString ?? "phone-unknown"
        #elseif os(watchOS)
        return WKInterfaceDevice.current().identifierForVendor?.uuidString ?? "watch-unknown"
        #else
        return "unknown"
        #endif
    }
}
