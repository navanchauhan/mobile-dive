import SwiftUI

struct FlightPage<Content: View, Bottom: View>: View {
    let title: LocalizedStringKey
    var id = "flight.done"
    let close: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) { content }
                    .frame(maxWidth: 560).frame(maxWidth: .infinity)
                    .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 28)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if Bottom.self != EmptyView.self { bottom.background(FlightPalette.paper) }
            }
            .background(FlightPalette.paper.ignoresSafeArea())
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(FlightPalette.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(title).font(Book.heading).lineLimit(1).minimumScaleFactor(0.65).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityAddTraits(.isHeader) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", action: close).buttonStyle(FlightTextButton()).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityIdentifier(id)
                }.sharedBackgroundVisibility(.hidden)
            }
        }
        .font(Book.body).foregroundStyle(FlightPalette.ink).tint(FlightPalette.action)
        .multilineTextAlignment(.leading).presentationBackground(FlightPalette.paper)
    }
}

extension FlightPage where Bottom == EmptyView {
    init(title: LocalizedStringKey, id: String = "flight.done", close: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, id: id, close: close, content: content, bottom: { EmptyView() })
    }
}

struct FlightSection<Content: View>: View {
    var title: LocalizedStringKey?
    var footer: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).font(Book.heading).foregroundStyle(FlightPalette.action)
                    .padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            }
            Hairline()
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row
                    Hairline()
                }
            }
            if let footer {
                Text(footer).font(Book.note).foregroundStyle(FlightPalette.detail).lineSpacing(2)
                    .padding(.top, 8).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct FlightRow<Trailing: View>: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Book.body)
                if let note { Text(note).font(Book.note).foregroundStyle(FlightPalette.detail) }
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, 10).frame(minHeight: 48).contentShape(Rectangle())
    }
}
extension FlightRow where Trailing == EmptyView {
    init(title: LocalizedStringKey, note: LocalizedStringKey? = nil) {
        self.init(title: title, note: note) { EmptyView() }
    }
}

struct RowAction: View {
    var leaves = false
    var body: some View {
        Text(leaves ? "Open" : "View").font(Book.label)
            .foregroundStyle(FlightPalette.action).accessibilityHidden(true)
    }
}

struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct FlightDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack {
                    configuration.label
                    Text(configuration.isExpanded ? "Hide" : "Show").font(Book.label)
                        .foregroundStyle(FlightPalette.action)
                }
            }
            .buttonStyle(RowButton())
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded {
                configuration.content.font(Book.body).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
            }
        }
    }
}
