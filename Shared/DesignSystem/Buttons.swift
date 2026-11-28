import SwiftUI

/// Styles for the three primary button shapes used across the app.
public struct PrimaryButtonStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(AppSpacing.m)
            .background(AppColors.accent, in: RoundedRectangle(cornerRadius: AppRadius.medium))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

public struct SecondaryButtonStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AppColors.accent)
            .frame(maxWidth: .infinity)
            .padding(AppSpacing.m)
            .background(AppColors.assistantBubble, in: RoundedRectangle(cornerRadius: AppRadius.medium))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
