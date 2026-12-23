import Foundation

// Session.sh adds LiveEvents and the media wait and invalidation methods.
private protocol RTCDataChannelDelegate {}
private final class RTCDataChannel {
    enum State { case connecting, open, closed }
    private let lock = NSLock()
    private var state = State.connecting
    let inspected = AsyncStream<Void>.makeStream()
    var readyState: State {
        get { lock.withLock { inspected.continuation.finish(); return state } }
        set { lock.withLock { state = newValue } }
    }
}

func checkStartupSignals() async throws {
    // Bound failures even if a readiness event was lost.
    let deadline = Task.detached {
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
        fatalError("Session startup waiter did not resume")
    }
    defer { deadline.cancel() }

    let early = TestTracks()
    early.frame()
    early.audio()
    let ready = try await early.waitForTracks()
    precondition(ready)
    for audioFirst in [true, false] {
        let tracks = TestTracks()
        if audioFirst { tracks.audio() } else { tracks.frame() }
        let waiter = Task { try await tracks.waitForTracks() }
        while !tracks.waiting { await Task.yield() }
        if audioFirst { tracks.frame() } else { tracks.audio() }
        let received = try await waiter.value
        precondition(received && !tracks.waiting)
    }
    for cancelled in [true, false] {
        let tracks = TestTracks()
        tracks.frame()
        let waiter = Task { try await tracks.waitForTracks() }
        while !tracks.waiting { await Task.yield() }
        if cancelled { waiter.cancel() } else { tracks.invalidate() }
        do {
            let received = try await waiter.value
            precondition(!cancelled && !received)
        } catch is CancellationError { precondition(cancelled) }
        precondition(!tracks.waiting)
    }

    let opened = RTCDataChannel()
    opened.readyState = .open
    try await LiveEvents().waitForOpen(opened)
    for state: RTCDataChannel.State in [.open, .closed, .connecting] {
        let events = LiveEvents(), channel = RTCDataChannel()
        let waiter = Task { try await events.waitForOpen(channel) }
        for await _ in channel.inspected.stream { break }
        if state == .connecting { waiter.cancel() }
        else {
            channel.readyState = state
            events.dataChannelDidChangeState(channel)
        }
        do { try await waiter.value; precondition(state == .open) }
        catch is GlideError { precondition(state == .closed) }
        catch is CancellationError { precondition(state == .connecting) }
    }
    print("PASS early and late media, invalidation, channel opening, closure and cancellation")
}

private final class TestTracks {
    private let lock = NSLock()
    private var firstTracks: AsyncStream<Void>.Continuation?
    private var current: Int?, sink: Int? = 1, changed: Int?
    private var audioAt = 0.0, videoAt = 0.0, peak = 0.0
    var waiting: Bool { lock.withLock { firstTracks != nil } }
    func frame() { lock.withLock { current = 1; if audioAt > 0 { firstTracks?.yield(()) } } }
    func audio() { lock.withLock { audioAt = 1; if current != nil { firstTracks?.yield(()) } } }
}
