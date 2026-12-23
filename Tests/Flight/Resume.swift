import Foundation
import CoreGraphics

// Session.sh inserts the live resume and motion approval methods below.
// All clocks, pictures, foreground reads and owner choices come from this fixture.
private enum FlightDevice { static let isPad = true }
private protocol PhoneCall: AnyObject {
    var alive: Bool { get }
    func say(_ words: String) -> Bool
    func fence()
    func arm()
    func confirmGesture(_ text: String) async -> Bool
}
private final class MockLine: PhoneCall {
    var alive = true, accepting = true, allow = false
    var sent = [String](), fences = 0, questions = 0
    var whileAsking: (() -> Void)?
    func say(_ words: String) -> Bool {
        if accepting { sent.append(words) }
        return accepting
    }
    func fence() { fences += 1 }
    func arm() {}
    func confirmGesture(_ text: String) async -> Bool {
        questions += 1
        whileAsking?()
        return allow
    }
}
private final class Panel {
    var pose: ScreenPose? = ScreenPose(id:1,width:1640,height:2360,turn:0,screens:1)
    var latestFrame: CGImage?, lastFrameAt = 100.0
    var top: Int32 = 42
    func current() async -> FlightScene? { FlightScene(ok:true,pid:top) }
}
final class ResumeChecks {
    private var session: (any PhoneCall)?
    private var driver: Panel? = Panel(), capture: Panel? = Panel()
    private var resumeGate = ResumeGate()
    private var book: TaskBook?
    private let ticket = UUID()
    private var now = 100.0, lastContext = 100.0, observedFrame = 100.0, changed = 98.0, askedAt = 0.0
    private var revision = 1, needsInstruction = false, status = ""
    private var stranger:Int32?, pending=false, returning:UUID?, expectedPID:Int32?, foregroundSample=100.0, lastApp=ReturnPlace()
    private var pid: Int32 = 42
    private var visible = true
    private var notices: ResumeChecks { self }
    private func issue(_ text: String) {}
    private func ready(_ id: UUID) -> Bool { visible && ticket == id }

    func run(_ fixture: CGImage, store: TaskStore) async {
        let line = MockLine()
        session = line
        book = TaskBook(record: TaskRecord(scope:"local"),store:store,scope:{"local"})
        resumeGate.interrupt(at:96)
        precondition(resumeGate.request("Observe only",at:97))
        func test() { tryResume(ticket,service:line) }
        test() // no picture
        capture?.latestFrame = SessionChecks.sample([])
        test() // blank
        capture?.latestFrame = fixture
        observedFrame = 97
        test() // an old render while the latest capture is new
        observedFrame = 100
        lastContext = 97
        test()
        lastContext = 100
        capture?.pose = nil
        test()
        capture?.pose = driver?.pose
        visible = false
        test()
        visible = true
        tryResume(UUID(),service:line)
        tryResume(ticket,service:MockLine())
        precondition(line.sent.isEmpty && line.fences == 0)
        test()
        test()
        precondition(line.sent == ["Observe only"] && line.fences == 1)
        resumeGate.interrupt(at:95)
        precondition(resumeGate.request("New step",at:96))
        line.accepting = false
        test()
        line.accepting = true
        test()
        precondition(needsInstruction && resumeGate.waiting && line.sent.count == 1)
        resumeGate = ResumeGate()
        func motion(_ expected: Bool, _ gesture: Gesture = .hold(0.5,0.5)) async {
            let ok = await approveMotion(gesture,service:line,id:ticket)
            precondition(ok == expected)
        }
        await motion(false) // denied
        line.allow = true
        await motion(false) // stale during consent
        line.whileAsking = { [unowned self] in
            self.now += 0.2
            self.capture?.lastFrameAt = self.now
        }
        driver?.top = 55
        await motion(false)
        driver?.top = pid
        await motion(true)
        await motion(true,.pinch(0.5,0.5,.zoomIn))
        line.whileAsking = { [unowned self] in
            self.now += 0.2
            self.capture?.lastFrameAt = self.now
            self.revision += 1
        }
        await motion(false)
        precondition(line.questions == 6)
        print("Passed actual resume gate and one-shot consent with blank, stale, changed, failed and fresh synthetic screens")
    }
}
