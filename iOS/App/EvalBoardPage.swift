import SwiftUI

/// Draw the stored observation at integer scale. The hit regions are local
/// board coordinates and never route to screen capture or device gestures.
private struct BoardImage: View {
    let frame: EvalTrace.Frame
    var body: some View {
        if let provider = CGDataProvider(data:frame.pixels as CFData),
           let image = CGImage(width:EvalBoard.width,height:EvalBoard.height,bitsPerComponent:8,
                               bitsPerPixel:8,bytesPerRow:EvalBoard.width,space:CGColorSpaceCreateDeviceGray(),
                               bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.none.rawValue),
                               provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) {
            Image(decorative:image,scale:1).interpolation(.none).resizable()
                .frame(width:256,height:192)
        }
    }
}

struct EvalBoardPage: View {
    let run: EvalLive
    let input: (EvalBoard.Input) -> Void
    let save: () -> Void
    let discard: () -> Void

    private var full: Bool { run.steps >= EvalLive.limit }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Tap a square to set a target. Move the dot or follow the local rule one step at a time.")
            Text("Marker \(EvalBoard.label(run.board.marker)) · Target \(run.board.goal.map(EvalBoard.label) ?? "unset")")
                .font(Book.label).accessibilityIdentifier("live.position")
            BoardImage(frame:run.frame)
                .overlay {
                    Grid(horizontalSpacing:0,verticalSpacing:0) {
                        ForEach(0..<EvalBoard.rows,id:\.self) { row in
                            GridRow {
                                ForEach(0..<EvalBoard.columns,id:\.self) { col in
                                    let n = row * EvalBoard.columns + col
                                    Button { input(.target(n)) } label: {
                                        Color.clear.frame(width:64,height:64).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("Choose \(EvalBoard.label(n))")
                                    .accessibilityIdentifier("live.cell.\(n)")
                                }
                            }
                        }
                    }
                }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:14) { directions }.fixedSize()
                VStack(alignment:.leading) { directions }
            }
            if let direction = run.suggestion {
                Button("Follow \(direction.rawValue)") { input(.follow) }.accessibilityIdentifier("live.follow")
            } else if run.board.goal != nil {
                Text("Target reached.").font(Book.note)
            }
        }.disabled(full)
        Text("\(run.steps) of \(EvalLive.limit) inputs · Discarded after 10 minutes").font(Book.note)
        ViewThatFits(in:.horizontal) {
            HStack(spacing:20) { controls }.fixedSize()
            VStack(alignment:.leading) { controls }
        }
    }

    private var directions: some View {
        ForEach(EvalBoard.Direction.allCases,id:\.rawValue) { direction in
            Button(direction.rawValue.capitalized) { input(.move(direction)) }
                .frame(minWidth:44,minHeight:44).accessibilityIdentifier("live.\(direction.rawValue)")
        }
    }
    @ViewBuilder private var controls: some View {
        Button("Save run",action:save).disabled(run.steps == 0).accessibilityIdentifier("live.save")
        Button("Stop and discard",role:.destructive,action:discard).accessibilityIdentifier("live.discard")
    }
}

struct EvalBoardReview: View {
    let trace: EvalTrace
    @State private var index = 0

    private func elapsed(_ event: EvalTrace.Event) -> String {
        let ns = event.uptime_ns - trace.events[0].uptime_ns
        return String(format:"%.3f ms",Double(ns)/1_000_000)
    }
    private func describe(_ action: String?) -> String {
        guard let action, let input = EvalBoard.Input(code:action) else { return "none" }
        if case .target(let n) = input { return "target " + EvalBoard.label(n) }
        return action
    }

    var body: some View {
        let frame = trace.blobs[index]
        let end = 3 + index * 6
        let advice = trace.events[end]
        let observation = trace.events[index == 0 ? 2 : end-2]
        VStack(alignment:.leading,spacing:10) {
            Text("Board replay").font(Book.heading).accessibilityAddTraits(.isHeader)
            Text("Frame \(frame.revision) of \(trace.blobs.count) · \(elapsed(observation))")
                .font(Book.label).accessibilityIdentifier("live.frame")
            BoardImage(frame:frame)
            HStack(spacing:24) {
                Button("Previous") { index -= 1 }.disabled(index == 0).accessibilityIdentifier("live.previous")
                Button("Next") { index += 1 }.disabled(index == trace.blobs.count-1).accessibilityIdentifier("live.next")
            }
            if index > 0 {
                let input = trace.events[end-5]
                let action = trace.events[end-4]
                let receipt = trace.events[end-3]
                let outcome = trace.events[end-1]
                Text("From frame \(index) · \(describe(input.action)) at \(elapsed(input))")
                Text("Sent \(describe(action.action)) at \(elapsed(action)). Accepted at \(elapsed(receipt)). Board \(outcome.result ?? "").")
                    .accessibilityIdentifier("live.outcome")
            }
            Text("Local rule at \(elapsed(advice)) · \(advice.result ?? "none")").font(Book.label)
            Text("Evaluation only. A receiver upload stays device-only. Mac replay requires a separate encrypted export.").font(Book.note)
        }
    }
}
