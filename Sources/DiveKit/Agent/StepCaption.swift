/// The line the user reads while a task runs: what Hover is doing.
///
/// It used to say "Rethinking…", "Untangling…" and "Thinking harder…" in turn from the fourth step of any task on, even
/// when all went well. Between two actions the last one stays; "Thinking harder…" is said only while the model reasons.
public struct StepCaption {
    private var action: String?
    public static let reasoning = "Thinking harder…"

    public init() {}

    public mutating func acted(_ caption: String) { action = caption }

    /// Waiting for the model. `start`: the word for this task until its first action.
    public func waiting(reasoning: Bool, start: String) -> String { reasoning ? Self.reasoning : action ?? start }
}
