/// One plant takes three drops. All state is local to the current session.
struct SproutProgress: Equatable {
    static let goal = 3
    private(set) var count = 0
    var isBlooming: Bool { count == Self.goal }

    mutating func water() {
        count = min(count + 1, Self.goal)
    }

    mutating func undo() {
        count = max(count - 1, 0)
    }

    mutating func reset() {
        count = 0
    }
}
