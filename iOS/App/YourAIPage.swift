import SwiftUI

/// Who runs the phone, and the choices that change how. Everything applies from
/// the next call.
struct YourAIPage: View {
    let brain: Brain
    let use: (Brain) -> Void
    let close: () -> Void
    @State private var setup = RouterSetup.saved

    var body: some View {
        FlightPage(title: "Your AI", id: "ai.done", close: close) {
            VStack(spacing: 10) {
                Choice(title: "Skydive", note: "On your ChatGPT plan", chosen: brain == .skydive, id: "ai.skydive") { use(.skydive) }
                Choice(title: "Your own mix", note: "On OpenRouter. Experimental", chosen: brain == .mix, id: "ai.mix") { use(.mix) }
            }
            if brain == .mix { MixSections(setup: $setup) } else {
                Text("OpenAI hears you and sees your screen.").modifier(SmallPrint())
            }
        }
        .onChange(of: setup) { _, next in RouterSetup.saved = next }
    }
}
struct SmallPrint: ViewModifier {
    func body(content: Content) -> some View {
        content.font(Book.note).foregroundStyle(FlightPalette.detail).lineSpacing(2)
            .padding(.horizontal, 16).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Choice: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    let chosen: Bool
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Book.heading)
                    Text(note).font(Book.note).foregroundStyle(FlightPalette.detail)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Text(chosen ? "Selected" : "Choose").font(Book.label).foregroundStyle(FlightPalette.action)
            }
            .padding(.vertical, 14).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Hairline() }
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier(id)
    }
}

private struct MixSections: View {
    @Binding var setup: RouterSetup
    @State private var credit: Double?
    @State private var last = RouterTally.last

    var body: some View {
        FlightSection(footer: footer) { Tradeoff(setup: $setup).padding(18) }
        FlightSection {
            NavigationLink { HandsPage(hands: $setup.hands) } label: {
                FlightRow(title: "Sees and taps", note: "\(setup.hands.name)") { RowAction() }
            }
            .buttonStyle(RowButton()).accessibilityIdentifier("ai.hands")
            NavigationLink { EarsPage(ears: $setup.ears) } label: {
                FlightRow(title: "Hears you", note: "\(setup.ears.name)") { RowAction() }
            }
            .buttonStyle(RowButton()).accessibilityIdentifier("ai.ears")
            NavigationLink { AdvancedPage(setup: $setup) } label: {
                FlightRow(title: "Advanced", note: setup.changes == 0 ? nil : "\(setup.changes) changed") { RowAction() }
            }
            .buttonStyle(RowButton()).accessibilityIdentifier("ai.advanced")
        }
        FlightSection(footer: "ElevenLabs hears you. \(setup.hands.maker) sees your screen.") {
            if let last {
                FlightRow(title: "Last call", note: "\(words(last))")
            }
            Link(destination: URL(string: "https://openrouter.ai/activity")!) {
                FlightRow(title: "OpenRouter credit") {
                    HStack(spacing: 6) {
                        if let credit { Text(credit, format: .currency(code: "USD")).font(.subheadline.weight(.semibold)).monospacedDigit() }
                        RowAction(leaves: true)
                    }
                }
            }
            .buttonStyle(RowButton())
        }
        .task { credit = await RouterCatalog.credit() }
    }
    private var footer: LocalizedStringKey? {
        if setup.hands.passed == nil { return "Not tested by us." }
        return setup.tuning.changes > 0 ? "Tested without your own settings." : nil
    }
    /// What the choices above did for its owner, in numbers only.
    private func words(_ tally: RouterTally) -> String {
        ["\(tally.requests) \(tally.requests == 1 ? "request" : "requests")", tally.each.map { ModelPrice.seconds($0) + " a step" }, ModelPrice.words(tally.dollars * 100)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// The three tested places between fast and careful, and what each one means.
private struct Tradeoff: View {
    @Binding var setup: RouterSetup
    private var place: Binding<Double> {
        Binding(get: { Double((setup.preset ?? .balanced).rawValue) }, set: { value in
            guard let preset = RouterSetup.Preset(rawValue: Int(value.rounded())), preset != setup.preset else { return }
            setup.hands = preset.model
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(Book.heading)
            VStack(spacing: 6) {
                Slider(value: place, in: 0...2, step: 1) { Text("Speed or accuracy") }
                .tint(FlightPalette.action).opacity(setup.preset == nil ? 0.45 : 1).accessibilityIdentifier("ai.tradeoff")
                .accessibilityValue(Text(title))
                HStack { Text("Faster"); Spacer(); Text("More accurate") }.font(.caption).foregroundStyle(FlightPalette.detail)
            }
            if setup.hands.passed != nil {
                HStack(alignment: .top, spacing: 10) {
                    Fact(value: setup.hands.pace.map(ModelPrice.seconds), label: "a step")
                    Fact(value: setup.hands.passed.map { "\($0) of \(RouterModel.trials)" }, label: "tests passed")
                    Fact(value: setup.hands.each.map(ModelPrice.words), label: "a request")
                }
            }
        }
    }
    private var title: LocalizedStringKey {
        switch setup.preset {
        case .fastest: "Fastest"
        case .balanced: "Balanced"
        case .careful: "Most careful"
        case nil: "Your own pick"
        }
    }
}
private struct Fact: View {
    let value: String?
    let label: LocalizedStringKey
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "–").font(Book.heading).monospacedDigit().contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(FlightPalette.detail).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
enum ModelPrice {
    static func words(_ cents: Double) -> String {
        cents < 1 ? "under 1¢" : cents < 100 ? "\(Int(cents.rounded()))¢" : (cents / 100).formatted(.currency(code: "USD"))
    }
    static func seconds(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(1)))) s" }
}
private extension RouterModel {
    var each: Double? { cents.map { $0 / 10 } }
}

private struct EarsPage: View {
    @Binding var ears: RouterSetup.Ears
    var body: some View {
        ChoicePage(title: "Hears you") {
            FlightSection(footer: "Both understand many languages.") {
                ForEach(RouterSetup.Ears.allCases) { option in
                    Pick(title: "\(option.name)", note: option.foresees ? "Can tell when you’re about to finish" : "Waits until you’ve finished",
                        chosen: option == ears) { ears = option }
                }
            }
        }
    }
}

private struct HandsPage: View {
    @Binding var hands: RouterModel
    @State private var others = [RouterModel]()
    @State private var failed = false
    @State private var query = ""
    private var found: [RouterModel] {
        let words = query.trimmingCharacters(in: .whitespaces)
        let known = Set(RouterModel.tested.map(\.id))
        return others.filter { !known.contains($0.id) && (words.isEmpty || $0.name.localizedStandardContains(words) || $0.maker.localizedStandardContains(words)) }
    }
    var body: some View {
        ChoicePage(title: "Sees and taps") {
            if query.isEmpty {
                FlightSection(title: "Tested on an iPhone screen", footer: "Time a step, tests passed, cost a request.") {
                    ForEach(RouterModel.tested) { model in row(model) }
                }
            }
            if !RouterModel.tested.contains(where: { $0.id == hands.id }), query.isEmpty {
                FlightSection(title: "Your pick") { row(hands) }
            }
            FlightSection(title: "Everything else on OpenRouter", footer: "Not tested by us. Some will miss.") {
                if found.isEmpty {
                    Text(failed ? "Couldn’t load the list. Check your connection." : others.isEmpty ? "Loading…" : "No match.")
                        .font(Book.note).foregroundStyle(FlightPalette.detail).padding(18).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(found.prefix(query.isEmpty ? 12 : 40)) { model in row(model) }
                }
            }
        }
        .searchable(text: $query, prompt: "Search models")
        .task {
            guard others.isEmpty else { return }
            do { others = try await RouterCatalog.models(); failed = others.isEmpty } catch { failed = true }
        }
    }
    private func row(_ model: RouterModel) -> some View {
        Pick(title: "\(model.name)", note: "\(facts(model))", chosen: model.id == hands.id) { hands = model }
    }
    private func facts(_ model: RouterModel) -> String {
        [model.maker, model.pace.map(ModelPrice.seconds), model.passed.map { "\($0) of \(RouterModel.trials)" },
         model.each.map { (model.pace == nil && $0 >= 1 ? "about " : "") + ModelPrice.words($0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// A second level inside the sheet, with the same reading width.
struct ChoicePage<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content }
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 28)
        }
        .background(FlightPalette.paper.ignoresSafeArea())
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
private struct Pick: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    let chosen: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Book.body)
                    Text(note).font(Book.note).foregroundStyle(FlightPalette.detail)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if chosen { Text("Selected").font(Book.label).foregroundStyle(FlightPalette.action) }
            }
            .padding(.horizontal, 18).padding(.vertical, 13).contentShape(Rectangle())
        }
        .buttonStyle(RowButton()).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
