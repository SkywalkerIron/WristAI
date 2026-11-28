import Foundation
import SwiftUI

/// Design tokens shared by both platforms. Every UI component reads from here
/// so the app has one consistent palette instead of scattered ad-hoc colors.
public enum AppColors {
    public static let accent = Color("AccentColor", bundle: nil)
    public static let userBubble = Color.blue.opacity(0.92)
    public static let assistantBubble = Color.secondary.opacity(0.16)
    public static let errorBubble = Color.red.opacity(0.14)
    public static let secondaryText = Color.secondary
    #if os(iOS)
    public static let cardBackground = Color(.secondarySystemBackground)
    #else
    public static let cardBackground = Color.gray.opacity(0.2)
    #endif
}

public enum AppSpacing {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
}

public enum AppRadius {
    public static let small: CGFloat = 8
    public static let medium: CGFloat = 14
    public static let large: CGFloat = 20
}

public enum AppTypography {
    public static let body = Font.body
    public static let headline = Font.headline
    public static let caption = Font.caption
    public static let mono = Font.system(.body, design: .monospaced)
}
