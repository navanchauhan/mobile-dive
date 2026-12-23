import SwiftUI

enum Edition: String, CaseIterable {
    case system = "System", paper = "Paper", night = "Night"
    static let key = "flight.edition"
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .paper: .light
        case .night: .dark
        }
    }
}

/// Day and night editions from web.navan.dev. System appearance also drives sheets.
enum FlightPalette {
    private static func editions(_ day: Int, _ night: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let paper = editions(0xf7f2e9, 0x161b1f)
    static let ink = editions(0x39332e, 0xe6decf)
    static let detail = editions(0x635b54, 0xbab5ab)
    static let action = editions(0x1a5b74, 0x8cc4d8)
    static let rule = editions(0xaca397, 0x605e59)
}

enum Book {
    static let wordmark = Font.custom("AbrilFatface-Regular", size: 54, relativeTo: .largeTitle)
    static let title = Font.custom("EBGaramond-Medium", size: 40, relativeTo: .largeTitle)
    static let heading = Font.custom("EBGaramond-SemiBold", size: 26, relativeTo: .title2)
    static let lead = Font.custom("EBGaramond-Regular", size: 24, relativeTo: .title3)
    static let body = Font.custom("EBGaramond-Regular", size: 21, relativeTo: .body)
    static let note = Font.custom("EBGaramond-Regular", size: 18, relativeTo: .callout)
    static let quote = Font.custom("EBGaramond-Italic", size: 25, relativeTo: .title3)
    static let label = Font.custom("Carlito-Regular", size: 18, relativeTo: .subheadline)
    static let control = Font.custom("Carlito-Bold", size: 18, relativeTo: .headline)
}

struct Hairline: View {
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle().fill(FlightPalette.rule).frame(height: 1 / scale).accessibilityHidden(true)
    }
}

struct FlightButton: ButtonStyle {
    enum Tone { case primary, quiet }
    let tone: Tone
    let large: Bool
    init(_ tone: Tone = .primary, large: Bool = false) {
        self.tone = tone
        self.large = large
    }
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let primary = tone == .primary
        configuration.label
            .font(Book.control).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: large ? 56 : 48)
            .foregroundStyle(primary ? FlightPalette.paper : FlightPalette.action)
            .background(primary ? FlightPalette.action : .clear)
            .underline(!primary)
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.65 : 1)
    }
}

struct FlightTextButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Book.label).foregroundStyle(FlightPalette.action)
            .underline(configuration.isPressed)
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.65 : 1)
    }
}
