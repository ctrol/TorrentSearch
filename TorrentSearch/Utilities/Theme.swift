import SwiftUI

enum AppTheme {
    static let accent = Color.accentColor
    static let cardBackground = Color(.secondarySystemBackground)
    static let subtleBorder = Color.primary.opacity(0.06)

    static let success = Color.green
    static let warning = Color.orange
    static let danger = Color.red
}

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension View {
    func appCard() -> some View {
        modifier(CardModifier())
    }
}

struct ToastModifier: ViewModifier {
    @Binding var message: String?

    /// toast 自动消失时长
    private let autoDismissAfter: UInt64 = 6_000_000_000

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                    .padding(.bottom, 28)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityHint("点按可关闭提示")
                    .onTapGesture { dismiss() }
                    // 自动消失：消息变化（含由 nil 变有值）时重新计时；task(id:) 在变化时自动取消旧计时
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: autoDismissAfter)
                        dismiss()
                    }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: message)
    }

    private func dismiss() {
        guard message != nil else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            message = nil
        }
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View {
        modifier(ToastModifier(message: message))
    }
}
