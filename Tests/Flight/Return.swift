// Session.sh appends the production lifecycle and navigation methods.
// No provider, native service, or persistent app installation is involved.
import Foundation
import CoreGraphics

private enum Phase { case live, connecting, idle }
private enum State { case active, background }
private struct App { var applicationState=State.active, isProtectedDataAvailable=true }
private struct Ask { let id=UUID() }
private enum FlightDevice { static let isPad=true }
private final class Capture {
    var size=CGSize(width:1068,height:1536)
    var latestFrame:CGImage?, lastFrameAt=100.0, lastAudioAt=100.0
    var pose:ScreenPose?=ScreenPose(id:1,width:1640,height:2360,turn:0,screens:1)
}
@MainActor private final class Driver {
    var actions=[Gesture]()
    var top=ProcessInfo.processInfo.processIdentifier
    var receipt:Int32?=42
    var pose:ScreenPose?=ScreenPose(id:1,width:1640,height:2360,turn:0,screens:1)
    var transition:(()->Void)?
    enum Sent {case sent, uncertain}
    func issueTracked(_ g:Gesture,app:String?,before:Double,display:ScreenPose?) async -> (Sent,Int32?) {
        precondition(g == .open("App") && app=="fixture")
        actions.append(g)
        return (receipt == nil ? .uncertain : .sent,receipt)
    }
    func issueHomeFromFlight(before:Double,stranger:Int32?) async ->Sent {
        actions.append(.home);transition?();return .sent
    }
    var identity:String?="fixture"
    func application(for pid:Int32) async -> String? { pid==42 ? identity : nil }
    var sample:(()->Void)?
    func readPose() async ->ScreenPose? {pose}
    func current(budget:UInt32) async ->FlightScene? {sample?();return await current()}
    func current() async ->FlightScene? {FlightScene(ok:true,pid:top)}
}
@MainActor private class PhoneCall {
    var onConnected:(() async throws->Void)?
    var mayRejoin=true,busyAt=90.0,voice=0,armed=false,alive=true
    var messages=[String](), answers=[Bool]()
    func answer(_ id:UUID,_ yes:Bool){answers.append(yes)}
    func say(_ s:String)->Bool {messages.append(s);return true}
    func close(){alive=false}
    func changeView(_ rev:UInt64,after:Double){}
    func arm(){armed=true}
    func fence(){}
    func connect(account:Int,capture:Capture,earlier:String?) async throws {
        precondition(earlier != nil)
        try await onConnected?()
    }
}
@MainActor private final class PhoneSession:PhoneCall {}
@MainActor private final class RouterCall:PhoneCall {
    init(setup:Setup){super.init()}
    enum Setup {case saved}
}
private final class Stub {
    var call=UUID(),paused=false
    func use(_ n:Int){}
    func mark(_ s:String,note:String?=nil){}
    func withdraw(){}
    func interrupt(){}
    func issue(_ s:String){}
    func restored(){}
    func connected(){}
    func stop(){}
}

@MainActor private final class Probe {
    var frontGate=ControlFrontGate(),frontWatch:Task<Void,Never>?
    var driver:Driver?=Driver(),capture:Capture?=Capture(),session:PhoneCall?,call:Task<Void,Never>?
    let account=0, desk=Stub(), microphone=Stub(), recovery=Stub(), notices=Stub(),voice=Stub()
    struct Tunnel {var connected=true}
    var tunnel:Tunnel?=Tunnel()
    let activity=Stub()
    var link:Stub?=Stub(),book:TaskBook?,resumeGate=ResumeGate(),needsInstruction=false
    var lastApp=ReturnPlace(),lastAnswer:String?,phase=Phase.live,app=App(),ask:Ask?,ticket=UUID(),status=""
    var rejoins=0,switches=0,recoveryCount=0,revision:UInt64=1,pid:Int32=0,stranger:Int32?,stuck=false
    var now=100.0,lineUp=99.0,askedAt=100.0,arriving=0.0,changed=0.0,lastContext=0.0,started=0.0,renewedAt=0.0
    var foregroundSample=0.0,observedFrame=0.0,returning:UUID?,expectedPID:Int32?,pending=false,continuing=false
    var brain=Brain.skydive,requestedTask:UUID?,taskScope="fixture"
    let taskStore:TaskStore
    let own=ProcessInfo.processInfo.processIdentifier
    init(_ store:TaskStore,_ fixture:CGImage,mix:Bool=false) {
        taskStore=store
        brain=mix ? .mix : .skydive
        capture?.latestFrame=fixture
        session=dial()
    }
    func wire(_ line:PhoneCall,_ id:UUID){observedFrame=0}
    func audit(_ value:String){}
    func check(_ id:UUID)throws{precondition(id==ticket)}
    func memoryFailure(){fatalError()}
    func finish(_ reason:FlightFault?,code:String){fatalError(code)}
    func readable(_ error:Error)->FlightFault? {nil}
    func waitActive(_ id:UUID,limit:Double)async throws{fatalError()}
    func supervise(_ id:UUID){}
    func savedTask() throws -> TaskRecord? {try taskStore.load(scope:taskScope)}
    func start(task:UUID?,gate:ResumeGate,continuation:Bool) {
        requestedTask=task;resumeGate=gate;continuing=continuation;phase = .connecting
    }
    func front(_ top:Int32) {
        now+=0.3
        app.applicationState=top==own ? .active : .background
        driver?.top=top
        capture?.lastAudioAt=now
        adopt(FlightScene(ok:true,pid:top),since:now-0.1)
    }
    func picture() {
        capture?.lastFrameAt=now
        observedFrame=now
        tryResume(ticket,service:session!)
    }
    func expect(_ expected:[Gesture])async {
        for _ in 0..<100 where returning != nil {try? await Task.sleep(for:.milliseconds(1))}
        precondition(returning==nil && driver!.actions==expected,"Unexpected navigation")
        driver?.actions=[]
    }
    func remember() {
        lastApp.opened("fixture",pid:42,at:now)
        precondition(lastApp.target(at:now)==nil)
        front(42)
        precondition(lastApp.target(at:now)?.pid==42)
    }
    func controlCall()async throws {
        phase = .connecting
        app.applicationState = .background
        driver?.top=42
        driver?.sample={ [unowned self] in self.now+=0.15 }
        func refused()async {
            do {try await connected(ticket,fromControl:true);fatalError("unsafe control start")}
            catch {precondition(!session!.armed && driver!.actions.isEmpty)}
        }
        capture?.lastAudioAt=0
        await refused()
        capture?.lastAudioAt=now
        tunnel?.connected=false
        await refused()
        tunnel?.connected=true
        driver?.pose=nil
        await refused()
        let turned=ScreenPose(id:1,width:1640,height:2360,turn:3,screens:1)
        driver?.pose=turned
        await refused() // changed while signaling
        capture?.pose=turned
        await refused() // frame still portrait
        capture?.size=CGSize(width:1536,height:1068)
        try openTask()
        try await connected(ticket,fromControl:true)
        precondition(pid==42 && session!.armed && phase == .live)
        precondition(lastApp.target(at:now)?.bundle=="fixture")
        await expect([])
        front(own)
        ask=Ask();allow(false)
        await expect([.open("App")])
        front(42);front(own)
        driver?.identity="reused.pid"
        precondition(reply("never target another process"))
        await expect([])
        precondition(needsInstruction && lastApp.destination == .unknown)
        print("Passed control return to verified initial app and refusal after PID reuse")
        try book!.begin(.tap(0.4,0.4))
        try book!.interrupt(.disconnected)
        phase = .idle
        do {try checkControlTask();fatalError("lost receipt overwritten")} catch let fault as FlightFault {
            precondition(fault.message.contains("Task memory"))
        }
        print("Passed control startup: missing audio, route loss, missing/changed pose, wrong frame, landscape activation without Home and unresolved receipt")
    }
    func run()async throws {
        try openTask()
        phase = .connecting
        driver?.transition={ [unowned self] in
            self.now+=0.8; self.app.applicationState = .background
            self.driver?.top=41;self.capture?.lastFrameAt=self.now
        }
        try await connected(ticket)
        await expect([.home])
        precondition(lastApp.destination == .home && session!.armed)
        precondition(reply("background"))
        await expect([])
        front(own)
        ask=Ask();allow(false)
        await expect([]) // Even an intentional previous Home is never replayed.
        remember()
        for _ in 1...25 {try book!.begin(.tap(0.5,0.5));try book!.resolve(.delivered)}
        precondition(book!.record.compactions==1)
        await expect([])
        ask=Ask();try book!.approval(true)
        dropped(ticket,session!,nil,code:"synthetic")
        await call?.value
        let line=session!
        precondition((line is RouterCall)==brain.routed && !line.armed && needsInstruction)
        precondition(book!.record.expiredApproval && ask==nil)
        allow(true)
        await expect([])
        front(own)
        precondition(reply("observe") && !reply("duplicate"))
        await expect([.open("App")])
        front(42);picture()
        front(42);picture()
        precondition(line.messages.isEmpty)
        capture?.pose=ScreenPose(id:1,width:2360,height:1640,turn:1,screens:1)
        front(42);picture()
        precondition(line.messages.isEmpty)
        driver?.pose=capture?.pose
        front(42);picture();picture()
        precondition(line.armed && line.messages==["observe"])
        front(own)
        ask=Ask();allow(true)
        await expect([.open("App")])
        precondition(line.answers==[true])
        front(42)
        ask=Ask();choose(ask!.id,false)
        await expect([])
        arriving=now+2
        front(77);front(own) // Owner changed apps during arrival grace.
        precondition(lastApp.destination == .unknown && reply("look"))
        await expect([])
        precondition(status==ResumeGate.selectionPrompt && line.messages==["observe"])
        front(77);front(77);front(77);picture()
        precondition(line.messages==["observe","look"])
        remember();front(own)
        precondition(reply("only in fixture"))
        await expect([.open("App")])
        front(77);front(77);front(77);picture()
        precondition(needsInstruction && line.messages.count==2)
        front(own)
        precondition(reply("manual step"))
        await expect([])
        front(77);front(77);front(77);picture()
        precondition(line.messages.last=="manual step")
        remember();front(own)
        driver?.top=77
        ask=Ask();allow(false)
        await expect([]) // Current owner focus changed before dispatch.
        front(77);remember();front(own)
        driver?.receipt=nil
        precondition(reply("never retry"))
        await expect([.open("App")])
        precondition(needsInstruction && lastApp.destination == .unknown)
        front(42);front(42);front(42);picture()
        precondition(line.messages.count==3)
        try book!.close(.paused)
        print("Passed",brain.routed ? "Mix" : "Skydive","synthetic dial, Home once, compaction, rejoin, expired approval, reply, manual switch, rotation and failed activation")
    }
    func unconfirmedLaunch()async throws {
        try openTask()
        lastApp.opened("fixture",pid:42,at:now)
        dropped(ticket,session!,nil,code:"synthetic")
        await call?.value
        front(42);front(own)
        precondition(lastApp.destination == .unknown && reply("inspect"))
        await expect([])
        precondition(status==ResumeGate.selectionPrompt && session!.messages.isEmpty)
        front(77);front(77);front(77);picture()
        precondition(session!.messages==["inspect"])
        try book!.close(.paused)
        print("Passed rejoin without a confirmed app, manual selection only")
    }
    func relaunch()async throws {
        let task=try savedTask()!
        phase = .idle
        resumeTask(task.id,step:"check once",newTask:false)
        precondition(continuing && phase == .connecting)
        try openTask()
        try await connected(ticket)
        await expect([])
        precondition(!session!.armed && status==ResumeGate.selectionPrompt)
        front(own);picture()
        front(70);picture()
        precondition(session!.messages.isEmpty)
        front(70);front(70);picture();picture()
        precondition(session!.messages==["check once"] && session!.armed)
        await expect([])
        print("Passed paused task relaunch with fresh selection, no Home, no replay")
    }
}

@MainActor enum ReturnChecks {
    static func run(_ fixture:CGImage) async throws {
        let dir=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        let store=TaskStore(directory:dir)
        for mix in [false,true] {
            let control=Probe(store,fixture,mix:mix)
            try await control.controlCall()
            let live=Probe(store,fixture,mix:mix)
            try await live.run()
            let restored=Probe(store,fixture,mix:mix)
            try await restored.relaunch()
            let unconfirmed=Probe(store,fixture,mix:mix)
            try await unconfirmed.unconfirmedLaunch()
        }
        var place=ReturnPlace()
        place.opened("fixture",pid:42,at:10)
        place.observe(42,since:9,at:11)
        precondition(place.target(at:11)==nil)
        place.observe(43,since:11,at:11)
        place.observe(42,since:11,at:11)
        precondition(place.target(at:11)==nil)
        place.opened("fixture",pid:42,at:12)
        place.observe(42,since:12,at:13)
        precondition(place.target(at:16)==nil)
    }
}
