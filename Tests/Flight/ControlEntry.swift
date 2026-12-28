// policy.sh appends the real intent host and background start method.
// Only the system boundaries are doubles. No account, permission prompt,
// screen, microphone, profile or network is available in this fixture.
import Foundation

@MainActor final class UIApplication {
    enum State {case active,background}
    static let shared=UIApplication()
    var applicationState=State.background,isProtectedDataAvailable=true
}
@MainActor final class AVAudioApplication {
    enum Permission {case granted,denied}
    static let shared=AVAudioApplication()
    var recordPermission=Permission.granted
}
@MainActor enum PairStore {static var present=true}
@MainActor struct FlightPath {
    let start:Double
    static var wifi=true
    static func onWiFi() async -> Bool { wifi }
}
@MainActor final class FlightModel {var busy=false,pairing=false,repairSuggested=false}
struct FlightFault:Error {
    let message:String
    static let pairSaved=Self(message:"pair"),microphone=Self(message:"mic")
    static func session(_ text:String)->Self {Self(message:text)}
}
struct ResumeGate {var waiting=false}
@MainActor final class FlightLive {
    @MainActor struct UserDefaults {
        static let standard=UserDefaults()
        func bool(forKey key:String)->Bool {key=="flight.completedSetup" && ControlHost.live.complete}
    }
    @MainActor final class Account {var reads=0;func restoreIfNeeded(){reads+=1}}
    struct Controls {
        var state=CallControl.idle
        func publish(){}
    }
    final class Picker {
        var starts=0,stops=0
        var cancel:(()->Void)?
        func startApprovedCapture() async {starts+=1;cancel?()}
        func stop() async {stops+=1}
    }
    let account=Account(),app=UIApplication.shared
    var phase=SoloPhase.idle,supportStep=SoloPhase.idle,controls=Controls()
    var signingIn=false,connected=true,signedIn=false,needsPairing=false,complete=true
    var requestedTask:UUID?=UUID(),resumeGate=ResumeGate(waiting:true),needsInstruction=true,continuing=true
    var closing:Task<Void,Never>?,ticket=UUID(),capture:Picker?=Picker()
    var stops=0,issues=0
    func fresh(){}
    func tell(_ text:String){issues+=1}
    var unresolved=false
    func checkControlTask() throws {if unresolved {throw FlightFault.session("uncertain")}}
    func begin(test:Bool,fromControl:Bool,path:FlightPath) {
        precondition(!test && fromControl && path.start>0)
        precondition(requestedTask==nil && !resumeGate.waiting && !needsInstruction && !continuing)
        phase = .sharing
        controls.state = .starting
    }
    func stop(){stops+=1;ticket=UUID();phase = .idle;controls.state = .idle}
}

@main struct EntryChecks {
    @MainActor static func main() async throws {
        let live=ControlHost.live, picker=live.capture!
        func start() async throws { _ = try await DiveControlIntent(.start).perform() }
        func refuse() async {
            do {try await start();fatalError("unsafe background start")} catch {}
            precondition(picker.starts==0)
        }
        _ = try await DiveControlIntent(.stop).perform()
        precondition(live.stops==0)
        live.app.isProtectedDataAvailable=false
        await refuse()
        live.app.isProtectedDataAvailable=true
        PairStore.present=false
        await refuse()
        PairStore.present=true
        live.connected=false
        await refuse()
        live.connected=true
        live.complete=false
        await refuse()
        live.complete=true
        AVAudioApplication.shared.recordPermission = .denied
        await refuse()
        AVAudioApplication.shared.recordPermission = .granted
        live.app.applicationState = .active
        try await start()
        precondition(CallRequest.shared.take() == .start && picker.starts==0)
        live.app.applicationState = .background
        picker.cancel={live.stop()}
        try await start()
        precondition(picker.starts==1 && picker.stops==1 && live.phase == .idle)
        picker.cancel=nil
        try await start()
        try await start() // stale UI still says Start
        precondition(picker.starts==2 && live.stops==1)
        _ = try await DiveControlIntent(.stop).perform()
        _ = try await DiveControlIntent(.stop).perform()
        precondition(live.phase == .idle && live.stops==2 && picker.starts==2)
        let requests=CallRequest.shared
        func shortcut() async throws { _ = try await StartSkydive().perform() }
        func handoff(_ action:CallRequest.Action) async throws {
            try await shortcut()
            precondition(requests.take()==action && requests.take()==nil && picker.starts==2)
        }
        let reads=live.account.reads
        live.app.isProtectedDataAvailable=false
        do {try await shortcut();fatalError("locked")} catch is CancellationError {}
        precondition(live.account.reads==reads && requests.take()==nil)
        live.app.isProtectedDataAvailable=true
        ControlHost.setup.busy=true; try await handoff(.setup); ControlHost.setup.busy=false
        ControlHost.setup.pairing=true; try await handoff(.setup); ControlHost.setup.pairing=false
        ControlHost.setup.repairSuggested=true; try await handoff(.setup); ControlHost.setup.repairSuggested=false
        PairStore.present=false; try await handoff(.setup); PairStore.present=true
        live.needsPairing=true; try await handoff(.setup); live.needsPairing=false
        live.connected=false; try await handoff(.setup); live.connected=true
        live.complete=false; try await handoff(.setup); live.complete=true
        AVAudioApplication.shared.recordPermission = .denied
        try await handoff(.setup)
        AVAudioApplication.shared.recordPermission = .granted
        live.app.applicationState = .active
        try await handoff(.start)
        live.app.applicationState = .background
        FlightPath.wifi = false
        try await handoff(.start)
        FlightPath.wifi = true
        live.unresolved=true
        do {try await shortcut();fatalError("unresolved")} catch let fault as FlightFault {
            precondition(fault.message=="uncertain" && requests.take()==nil && picker.starts==2)
        }
        live.unresolved=false
        picker.cancel={live.stop()}
        try await shortcut()
        precondition(picker.starts==3 && picker.stops==2 && live.phase == .idle)
        picker.cancel=nil
        try await shortcut()
        precondition(picker.starts==4 && live.phase == .sharing && requests.take()==nil)
        try await shortcut()
        precondition(picker.starts==4 && live.phase == .idle && live.stops==4 && requests.take()==nil)
        print("PASS Siri/Action button perform: protected data, setup-only fallback, foreground start, uncertain action, cancel, background picker, second press stops")
        print("PASS intent entry: lock, pairing, sign-in, setup, mic, app handoff, clean task, cancel cleanup and stale start/stop")
    }
}
