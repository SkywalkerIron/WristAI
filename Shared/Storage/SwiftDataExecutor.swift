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
    ///
    /// The context is reused for the whole lifetime of the executor, so a
    /// failed unit of work *must* be rolled back: otherwise its pending
    /// inserts/deletes stay registered in the context and get committed by the
    /// next successful `save()` — a delete that "failed" would silently take
    /// effect one transaction later.
    public func perform<T: Sendable>(_ work: @Sendable (ModelContext) throws -> T) throws -> T {
        let context = context()
        do {
            let result = try work(context)
            if context.hasChanges {
                try context.save()
            }
            return result
        } catch {
            context.rollback()
            throw error
        }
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
    public struct LocalStores {
        public let chat: any ChatStore
        public let configuration: any ConfigurationStore
        public let persistenceWarning: String?
    }

    public static func openLocalStores() -> LocalStores {
        do {
            let container = try makeContainer()
            return LocalStores(
                chat: SwiftDataChatStore(container: container),
                configuration: SwiftDataConfigurationStore(container: container),
                persistenceWarning: nil
            )
        } catch {
            let warning = "本地存储不可用。此次新增的配置和聊天会在退出 App 后丢失。请重新打开 App 检查。"
            AppLogger(category: "Storage").error("Could not open the persistent SwiftData store")
            return LocalStores(
                chat: InMemoryChatStore(),
                configuration: InMemoryConfigurationStore(),
                persistenceWarning: warning
            )
        }
    }
    // `Schema` is a non-Sendable class, so a stored static would trip Swift 6
    // strict concurrency ("shared mutable state"). Building it on demand keeps
    // the enum free of global state; the construction is cheap.
    public static var schema: Schema {
        Schema([
            ChatSessionRecord.self,
            ChatMessageRecord.self,
            ProviderRecord.self,
            ModelRecord.self,
            AssistantRecord.self
        ])
    }

    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
