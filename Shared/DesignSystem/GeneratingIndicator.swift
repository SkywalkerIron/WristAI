import SwiftUI

/// Loading indicator for the assistant's reply while streaming.
public struct GeneratingIndicator: View {
    @State private var phase = 0
    private let timer = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()

    public init() {}

    public var body: some View {
        HStack(spacing: 4) {
            Text("正在生成")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ForEach(0..<3) { index in
                Circle()
                    .fill(Color.secondary.opacity(index == phase ? 1 : 0.3))
                    .frame(width: 4, height: 4)
                    .scaleEffect(index == phase ? 1.2 : 0.9)
            }
        }
        .onReceive(timer) { _ in
            phase = (phase + 1) % 3
        }
        .accessibilityLabel("正在生成回复")
    }
}
