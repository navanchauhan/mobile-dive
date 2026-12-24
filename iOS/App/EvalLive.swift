import Foundation

/// Only an in-process board with an independently identified local rule is
/// eligible. No provider callbacks, arbitrary text or screen buffers enter it.
enum EvalIndependence {
    static let board = "owned_board_v1"
    static let rule = "horizontal_first_v1"

    static func allows(source: String, policy: String) -> Bool {
        source == board && policy == rule
    }
}

/// A local task surface, independent of UIKit and the device input driver.
/// The raster displayed by the page is also the observation saved for replay.
struct EvalBoard: Equatable {
    static let columns = 4, rows = 3, cell = 32
    static let width = columns * cell, height = rows * cell
    static let cells = 0..<(columns * rows)
    var marker = 0
    var goal: Int?

    enum Direction: String, CaseIterable {
        case left, right, up, down
    }
    enum Input: Equatable {
        case target(Int), move(Direction), follow
        var code: String {
            switch self {
            case .target(let n): "target \(n)"
            case .move(let d): "move \(d.rawValue)"
            case .follow: "follow"
            }
        }
        init?(code: String) {
            if code == "follow" { self = .follow }
            else if code.hasPrefix("move "), let d = Direction(rawValue:String(code.dropFirst(5))) { self = .move(d) }
            else if code.hasPrefix("target "), let n = Int(code.dropFirst(7)), cells.contains(n) { self = .target(n) }
            else { return nil }
            guard self.code == code else { return nil }
        }
    }
    static func label(_ n: Int) -> String {
        ["A","B","C","D"][n % columns] + String(n / columns + 1)
    }

    /// Pure board transition, also used to check the consistency of a record.
    func next(_ input: Input) throws -> Self {
        var copy = self
        switch input {
        case .target(let n):
            guard Self.cells.contains(n) else { throw EvalFailure.invalid }
            copy.goal = n
        case .move(let direction):
            switch direction {
            case .left: if marker % Self.columns > 0 { copy.marker -= 1 }
            case .right: if marker % Self.columns < Self.columns-1 { copy.marker += 1 }
            case .up: if marker >= Self.columns { copy.marker -= Self.columns }
            case .down: if marker < Self.columns*(Self.rows-1) { copy.marker += Self.columns }
            }
        case .follow: throw EvalFailure.invalid // Resolve to a concrete move before dispatch.
        }
        return copy
    }

    func raster() -> Data {
        let size = Self.cell
        var pixels = Data(repeating:248,count:Self.width * Self.height)
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                let index = y / size * Self.columns + x / size
                let i = y * Self.width + x
                let a = x % size, b = y % size
                let border = min(a,b,size-1-a,size-1-b)
                if border == 0 { pixels[i] = 196 }
                if goal == index && (3...4).contains(border) { pixels[i] = 48 }
                if marker == index && (a-16)*(a-16) + (b-16)*(b-16) <= 49 { pixels[i] = 24 }
            }
        }
        return pixels
    }
}

protocol EvalBoardPolicy {
    var provenance: String { get }
    func suggestion(for board: EvalBoard) -> EvalBoard.Direction?
}

/// This policy is a rule. It has no weights, service connection or text input.
struct EvalLocalRule: EvalBoardPolicy {
    let provenance = EvalIndependence.rule
    func suggestion(for board: EvalBoard) -> EvalBoard.Direction? {
        guard let goal = board.goal, goal != board.marker else { return nil }
        let dx = goal % EvalBoard.columns - board.marker % EvalBoard.columns
        if dx != 0 { return dx > 0 ? .right : .left }
        return goal > board.marker ? .down : .up
    }
}

/// A grant is scoped to one foreground visit and one run. Every callback also
/// names the observation the owner acted on. There is no pending action queue.
struct EvalLive {
    static let limit = 128
    static let lifetime: UInt64 = 600_000_000_000
    let id: UUID
    private let policy: any EvalBoardPolicy
    private let clock: () -> UInt64
    private(set) var board = EvalBoard()
    private(set) var suggestion: EvalBoard.Direction?
    private var frames = [EvalTrace.Frame]()
    private var log = [EvalTrace.Event]()
    private var basis = 0
    var frame: EvalTrace.Frame { frames[frames.count-1] }
    var steps: Int { frames.count-1 }
    var eligible: Bool {
        EvalIndependence.allows(source:EvalIndependence.board,policy:policy.provenance)
    }

    init(id: UUID, source: String, policy: any EvalBoardPolicy, clock: @escaping () -> UInt64) throws {
        guard EvalIndependence.allows(source:source,policy:policy.provenance) else { throw EvalFailure.denied }
        #if DIVE_FLIGHT
        guard policy is EvalLocalRule else { throw EvalFailure.denied }
        #endif
        self.id = id
        self.policy = policy
        self.clock = clock
        try append(.consent,result:"approved")
        try append(.context,result:policy.provenance)
        try observe()
        try recommend()
    }

    private mutating func append(_ kind: EvalTrace.Kind, basis: Int? = nil, action: String? = nil,
                                 result: String? = nil) throws {
        let t = clock()
        guard eligible, t >= (log.last?.uptime_ns ?? 0),
              t - (log.first?.uptime_ns ?? t) <= Self.lifetime else { throw EvalFailure.denied }
        log.append(.init(seq:log.count,uptime_ns:t,kind:kind,revision:max(1,frames.count),
                         basis:basis,action:action,result:result))
    }
    private mutating func observe() throws {
        frames.append(.init(revision:frames.count+1,pixels:board.raster()))
        basis = log.count
        try append(frames.count == 1 ? .frame : .observed)
    }
    private mutating func recommend() throws {
        guard eligible else { throw EvalFailure.denied }
        suggestion = policy.suggestion(for:board)
        try append(.advice,basis:basis,result:suggestion?.rawValue ?? "none")
    }
    mutating func accept(_ input: EvalBoard.Input) throws {
        guard steps < Self.limit else { throw EvalFailure.full }
        let action: EvalBoard.Input
        if input == .follow {
            guard let suggestion else { throw EvalFailure.invalid }
            action = .move(suggestion)
        } else { action = input }
        let previous = board
        try append(.input,basis:basis,action:input.code)
        try append(.dispatched,basis:basis,action:action.code)
        board = try board.next(action)
        try append(.receipt,basis:basis,action:action.code,result:"accepted")
        try observe()
        let changed = frames[steps-1].pixels != frame.pixels
        guard changed == (previous != board) else { throw EvalFailure.invalid }
        try append(.outcome,basis:basis,result:changed ? "changed" : "unchanged")
        try recommend()
    }
    mutating func finish() throws -> EvalTrace {
        guard steps > 0 else { throw EvalFailure.invalid }
        try append(.end)
        return EvalTrace(schema:2,run:id,epoch:1,source:EvalIndependence.board,purpose:"eval",
            training_allowed:false,clock:"uptime_ns",width:EvalBoard.width,height:EvalBoard.height,
            geometry:"row_major_top_left_gray8",objective:"reach_owner_target",blobs:frames,events:log)
    }
}

extension EvalTrace {
    /// Frame 1 has the initial advice. Each step has six events, with the
    /// outcome linked to the new observation and the input to the previous one.
    func validateLive() throws {
        guard schema == 2, epoch == 1, purpose == "eval", !training_allowed,
              clock == "uptime_ns", geometry == "row_major_top_left_gray8",
              width == EvalBoard.width, height == EvalBoard.height, objective == "reach_owner_target",
              audio_pcm16_16k == nil,
              (2...EvalLive.limit+1).contains(blobs.count), events.count == 5 + 6*(blobs.count-1),
              let rule = events[1].result, EvalIndependence.allows(source:source,policy:rule)
        else { throw EvalFailure.invalid }

        var i = 0, revision = 1, board = EvalBoard()
        func expect(_ kind: Kind, basis: Int? = nil, action: String? = nil, result: String? = nil) throws {
            let e = events[i]
            guard e.seq == i, e.kind == kind, e.revision == revision, e.basis == basis,
                  e.action == action, e.result == result, e.payload == nil,
                  i == 0 || e.uptime_ns >= events[i-1].uptime_ns,
                  e.uptime_ns - events[0].uptime_ns <= EvalLive.lifetime else { throw EvalFailure.invalid }
            i += 1
        }
        try expect(.consent,result:"approved")
        try expect(.context,result:rule)
        for index in blobs.indices {
            let current = blobs[index]
            guard current == Frame(revision:revision,pixels:board.raster()) else { throw EvalFailure.invalid }
            let basis = i
            try expect(index == 0 ? .frame : .observed)
            if index > 0 {
                let changed = blobs[index-1].pixels != current.pixels
                try expect(.outcome,basis:basis,result:changed ? "changed" : "unchanged")
            }
            let suggestion = EvalLocalRule().suggestion(for:board)
            try expect(.advice,basis:basis,result:suggestion?.rawValue ?? "none")
            if index == blobs.count-1 { break }
            guard let code = events[i].action, let input = EvalBoard.Input(code:code) else { throw EvalFailure.invalid }
            try expect(.input,basis:basis,action:code)
            let action: EvalBoard.Input
            if input == .follow {
                guard let suggestion else { throw EvalFailure.invalid }
                action = .move(suggestion)
            } else { action = input }
            try expect(.dispatched,basis:basis,action:action.code)
            try expect(.receipt,basis:basis,action:action.code,result:"accepted")
            board = try board.next(action)
            revision += 1
        }
        try expect(.end)
    }
}
