import Foundation

// The two methods below are copied from PhoneCapture by Screens.sh.
// Simulate the iPhone's refusal to activate audio after the picker appears.
@MainActor final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    var applicationState = State.background
    var isProtectedDataAvailable = true
}

@MainActor final class AVAudioSession {
    enum Category { case playback, playAndRecord }
    enum Mode { case `default` }
    enum Option { case mixWithOthers, defaultToSpeaker, allowBluetoothHFP, notifyOthersOnDeactivation }
    enum ErrorCode: Int { case cannotStartPlaying = 561015905 }
    static let shared = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { shared }
    var categories = [Category]()
    var active = false
    var refused = false
    func setCategory(_ category: Category, mode: Mode, options: [Option]) throws {
        precondition(options.contains(.mixWithOthers))
        categories.append(category)
    }
    func setActive(_ enabled: Bool, options: Option? = nil) throws {
        if enabled && refused {
            throw NSError(domain: NSOSStatusErrorDomain, code: ErrorCode.cannotStartPlaying.rawValue)
        }
        active = enabled
    }
}

@MainActor final class VoiceCapture {
    static weak var audioOwner: VoiceCapture?
    enum Stage { case idle, picker }
    var stage = Stage.idle
    var onApproval: (() -> Void)?
    var systemSpeech = false

    static func check() throws {
        let app = UIApplication.shared, session = AVAudioSession.shared
        let screen = VoiceCapture()
        var step = CaptureStep.category
        precondition(!screen.prepareControlPlayback { true })
        screen.onApproval = {}
        app.isProtectedDataAvailable = false
        precondition(!screen.prepareControlPlayback { true })
        app.isProtectedDataAvailable = true
        app.applicationState = .active
        precondition(!screen.prepareControlPlayback { true })
        app.applicationState = .background
        precondition(session.categories.isEmpty)
        precondition(!screen.prepareControlPlayback { false })
        precondition(!session.active && audioOwner == nil)
        precondition(screen.prepareControlPlayback { true })
        precondition(audioOwner === screen && session.active)
        screen.stage = .picker
        session.refused = true
        try screen.configureAudio(&step)
        precondition(!screen.systemSpeech && session.categories == [.playback,.playback])
        audioOwner = nil
        try session.setActive(false)

        let fallback = VoiceCapture()
        fallback.onApproval = {}
        precondition(!fallback.prepareControlPlayback { preconditionFailure() })
        try fallback.configureAudio(&step)
        precondition(fallback.systemSpeech && !session.active && audioOwner == nil)

        session.refused = false
        let manual = VoiceCapture()
        try manual.configureAudio(&step)
        precondition(session.categories.last == .playAndRecord && session.active && audioOwner === manual)
        print("PASS control output before approval, fallback, failed player cleanup and manual call audio")
    }
}
