import SwiftUI

/// The only way to publish durable notes or settle an unknown outcome.
struct TaskPage: View {
    @ObservedObject var model: FlightLive
    let close: () -> Void
    let resume: (UUID, String, Bool) -> Void
    @State private var task: TaskRecord?
    @State private var notes = TaskNotes()
    @State private var step = ""
    @State private var review: TaskRecord.Review?
    @State private var failed = false
    @State private var confirmClear = false
    @State private var saved = false

    private var canResume: Bool {
        var gate = ResumeGate()
        gate.interrupt(at: 0)
        return notes.valid && gate.request(step, at: 1) && (task?.unresolved ?? 0) == 0
    }
    private func save(start: Bool) {
        do {
            let id = try model.saveTask(notes, id: task?.id, evidence: review)
            if start { resume(id, step, task == nil); return }
            task = try model.savedTask()
            review = nil
            saved = true
        } catch { failed = true }
    }
    private func field(_ label: LocalizedStringKey, _ value: Binding<String>) -> some View {
        TextField(label, text: value, prompt: Text(label).foregroundColor(FlightPalette.detail))
            .frame(minHeight: 44)
    }
    var body: some View {
        NavigationStack {
            List {
                if failed {
                    Text("Memory is unavailable, expired or belongs to a different connection. Clear it to start over.")
                } else {
                    if let task {
                        Section("Last task · \(task.status.rawValue)") {
                            Text("\(task.position) inputs · \(task.delivered) delivered · \(task.compactions) compactions · \(task.historyCuts) history trims")
                            if task.expiredApproval { Text("An unanswered approval expired. Ask again if needed.") }
                            if task.unresolved > 0 {
                                let kind = task.recent.last?.action.rawValue ?? "input"
                                Text("The last \(kind) may have happened. Check the result yourself. If it’s hidden, leave this unresolved.")
                                Picker("Result", selection: $review) {
                                    Text("Uncertain").tag(TaskRecord.Review?.none)
                                    Text("I saw the result").tag(TaskRecord.Review.observed as TaskRecord.Review?)
                                    Text("I verified no change").tag(TaskRecord.Review.noChange as TaskRecord.Review?)
                                }
                                Text("Save your review first. Nothing will be retried automatically.")
                            }
                        }.listRowBackground(Color.clear)
                    }
                    Section {
                        field("New instruction", $step)
                            .accessibilityIdentifier("task.next")
                        Button(task == nil ? "Start with notes" : "Resume with new instruction") { save(start: true) }
                            .frame(minHeight: 44).disabled(!canResume).accessibilityIdentifier("task.resume")
                    } footer: {
                        Text("After you approve sharing, \(model.brain.name) receives your notes and new instruction. Previous approvals expire.").font(Book.note)
                        if task != nil { Text(ResumeGate.selectionPrompt).font(Book.note) }
                    }.listRowBackground(Color.clear)
                    Section {
                        field("Original objective", $notes.original).accessibilityIdentifier("task.original")
                        field("Current objective", $notes.current)
                        field("Constraints", $notes.constraints)
                        field("Corrections", $notes.corrections)
                        field("Known facts", $notes.facts)
                        field("Confirmed outcomes", $notes.completed)
                        field("Still to do", $notes.remaining)
                        if !notes.valid { Text("Remove sensitive text or shorten each note to 512 bytes.").foregroundStyle(.red) }
                    } header: { Text("Your notes").font(Book.heading).foregroundStyle(FlightPalette.action) } footer: {
                        Text("Keep secrets out. Only these notes and input counts and types are saved. Voice instructions need to be restated. Memory expires after 24 hours of inactivity. Starting from the main screen replaces this task.")
                    }.listRowBackground(Color.clear)
                }
                Button("Clear task memory", role: .destructive) { confirmClear = true }
                    .accessibilityIdentifier("task.clear").listRowBackground(Color.clear)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .background(FlightPalette.paper.ignoresSafeArea())
            .textCase(nil).font(Book.label).foregroundStyle(FlightPalette.ink).tint(FlightPalette.action)
            .toolbarBackground(FlightPalette.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .autocorrectionDisabled().privacySensitive()
            .navigationTitle(saved ? "Task saved" : "Task memory").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(saved ? "Task saved" : "Task memory").font(Book.heading).lineLimit(1).minimumScaleFactor(0.65).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close).buttonStyle(FlightTextButton()).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(start: false) }.disabled(failed || !notes.valid)
                        .buttonStyle(FlightTextButton()).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityIdentifier("task.save")
                }.sharedBackgroundVisibility(.hidden)
            }
            .confirmationDialog("Clear all notes and progress?", isPresented: $confirmClear) {
                Button("Clear memory", role: .destructive) {
                    do { try model.clearTask(); close() } catch { failed = true }
                }.accessibilityIdentifier("task.confirmClear")
            }
            .onChange(of: review) { if review != nil { saved = false } }
            .onChange(of: notes) { saved = false }
            .onAppear {
                do {
                    task = try model.savedTask()
                    notes = task?.notes ?? TaskNotes()
                } catch { failed = true }
            }
        }
    }
}
