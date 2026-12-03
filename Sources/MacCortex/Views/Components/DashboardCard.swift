import SwiftUI

/// Ruhige Karte für das Dashboard, optional mit Element rechts im Kopf.
struct DashboardCard<Accessory: View, Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                accessory
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.separator.opacity(0.5))
        )
    }
}

extension DashboardCard where Accessory == EmptyView {
    init(title: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.accessory = EmptyView()
        self.content = content()
    }
}

/// Hinweiszeile mit Symbol, Text und optionaler Aktion.
struct NoticeRow<Action: View>: View {
    let systemImage: String
    let tint: Color
    let text: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
        }
        .font(.callout)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

extension NoticeRow where Action == EmptyView {
    init(systemImage: String, tint: Color, text: String) {
        self.systemImage = systemImage
        self.tint = tint
        self.text = text
        self.action = EmptyView()
    }
}
