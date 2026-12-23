import SwiftUI
import UIKit

/// The numbered steps for one failure.
struct FaultSteps: View {
    let fault: FlightFault
    var body: some View {
        if !fault.steps.isEmpty {
            VStack(alignment: .leading, spacing: 13) {
                ForEach(Array(fault.steps.map { FlightDevice.wording($0) }.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 11) {
                        Text("\(index + 1)")
                            .font(.footnote.weight(.bold).monospacedDigit())
                            .foregroundStyle(FlightPalette.action)
                            .frame(minWidth: 12, alignment: .trailing)
                            .accessibilityHidden(true)
                        Text(step).font(Book.note).foregroundStyle(FlightPalette.ink)
                            .lineSpacing(2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Step \(index + 1). \(step)")
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 17)
            .frame(maxWidth: 380)
            .accessibilityIdentifier("flight.fault.steps")
        }
    }
}

/// Opens the report. The code stays visible so it can be read out or searched.
struct FaultDetailsButton: View {
    let fault: FlightFault
    let report: String
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 6) {
                Text("Details")
                Text(fault.label).font(.footnote.weight(.semibold).monospaced())
                    .foregroundStyle(FlightPalette.detail)
            }
        }
        .buttonStyle(FlightTextButton())
        .accessibilityLabel("Details, code \(fault.label)")
        .accessibilityIdentifier("flight.fault.details")
        .sheet(isPresented: $showing) { FaultSheet(fault: fault, report: report) }
    }
}

struct FaultSheet: View {
    let fault: FlightFault
    let report: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    var body: some View {
        FlightPage(title: "\(fault.label)", id: "flight.fault.done", close: { dismiss() }) {
            VStack(alignment: .leading, spacing: 6) {
                Text(FlightDevice.wording(fault.title)).font(Book.heading).accessibilityAddTraits(.isHeader)
                Text(FlightDevice.wording(fault.message)).font(Book.body).foregroundStyle(FlightPalette.detail).lineSpacing(2)
            }
            .padding(.horizontal, 6)
            FlightSection {
                Link(destination: fault.link) {
                    FlightRow(title: "How to fix \(fault.label)", note: "Open the troubleshooting guide") {
                        RowAction(leaves: true)
                    }
                }
                .buttonStyle(RowButton()).accessibilityIdentifier("flight.fault.guide")
            }
            FlightSection(title: "Report",
                footer: "Setup steps, simple counts, sound levels, screen sizes, iPhone model and iOS version only. No names, addresses, account details or screen contents. Nothing is sent unless you share it.") {
                ScrollView(.horizontal) {
                    Text(verbatim: report).font(.caption.monospaced()).lineSpacing(3).textSelection(.enabled).padding(16)
                        .accessibilityIdentifier("flight.fault.report")
                }
                .scrollIndicators(.visible)
            }
        } bottom: {
            // Always in view, also on a short screen.
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = report
                    copied = true
                } label: {
                    Text(copied ? "Copied" : "Copy report")
                }
                .buttonStyle(FlightButton())
                .accessibilityLabel(copied ? "Copied" : "Copy report").accessibilityIdentifier("flight.fault.copy")
                ShareLink(item: report) { Text("Share") }
                    .buttonStyle(FlightButton(.quiet)).accessibilityIdentifier("flight.fault.share")
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
        .presentationDetents([.large])
    }
}

@MainActor enum AppSettings {
    static func open() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
    static func notifications() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }
}
