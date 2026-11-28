import Foundation
import SwiftData

/// Owns the `ModelContainer` and serialises every database access through one
/// `ModelContext` inside an actor, so the repositories stay `Sendable` without
/// scattering `@MainActor` requirements across the app.
public actor SwiftDataExecutor {
    private let container: ModelContainer
    private var cachedContext: ModelContext?

    public init(container: ModelContainer) {
        self.container = container
    }

    /// Runs `work` on the executor's context and saves if anything changed.
    public func perform<T>(_ work: (ModelContext) throws -> T) throws -> T {
        let context = context()
        let result = try work(context)
        if context.hasChanges {
            try context.save()
        }
        return result
    }

    private func context() -> ModelContext {
        if let cachedContext { return cachedContext }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        cachedContext = context
        return context
    }
}

/// Schema + container factory.
public enum DataStore {
    public static let schema = Schema([
        ChatSessionRecord.self,
        ChatMessageRecord.self,
        ProviderRecord.self,
        ModelRecord.self,
        AssistantRecord.self
    ])

    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
