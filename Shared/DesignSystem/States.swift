import SwiftUI

/// Reusable empty / loading / error states.
public struct EmptyStateView: View {
    let title: String
    let subtitle: String
    let icon: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    public init(title: String, subtitle: String, icon: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: AppSpacing.l) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            VStack(spacing: AppSpacing.xs) {
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(maxWidth: 220)
            }
        }
        .padding(AppSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

public struct LoadingStateView: View {
    let title: String
    public init(title: String = "加载中…") {
        self.title = title
    }

    public var body: some View {
        VStack(spacing: AppSpacing.m) {
            ProgressView()
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct ErrorStateView: View {
    let message: String
    var retryTitle: String? = nil
    var retry: (() -> Void)? = nil

    public init(message: String, retryTitle: String? = nil, retry: (() -> Void)? = nil) {
        self.message = message
        self.retryTitle = retryTitle
        self.retry = retry
    }

    public var body: some View {
        EmptyStateView(
            title: "出错了",
            subtitle: message,
            icon: "exclamationmark.triangle.fill",
            actionTitle: retryTitle,
            action: retry
        )
    }
}
