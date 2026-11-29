import Foundation
import SwiftData

/// SwiftData backed implementation of `ConfigurationStore`.
public final class SwiftDataConfigurationStore: ConfigurationStore {
    private let executor: SwiftDataExecutor

    public init(container: ModelContainer) {
        self.executor = SwiftDataExecutor(container: container)
    }

    // MARK: - Providers

    public func fetchProviders() async throws -> [APIProvider] {
        try await executor.perform { context in
            let descriptor = FetchDescriptor<ProviderRecord>(sortBy: [SortDescriptor(\.sortOrder)])
            return try context.fetch(descriptor).map(\.domain)
        }
    }

    public func saveProvider(_ provider: APIProvider) async throws {
        try await executor.perform { context in
            try Self.upsert(provider, in: context)
        }
    }

    public func saveService(_ provider: APIProvider, models: [AIModel]) async throws {
        try await executor.perform { context in
            try Self.upsert(provider, in: context)
            try Self.upsert(models, in: context)
        }
    }

    private static func upsert(_ provider: APIProvider, in context: ModelContext) throws {
        if let existing = try providerRecord(provider.id, in: context) {
            existing.apply(provider)
        } else {
            context.insert(ProviderRecord(provider))
        }
    }

    public func deleteProvider(id: UUID) async throws {
        try await executor.perform { context in
            if let record = try Self.providerRecord(id, in: context) {
                context.delete(record)
            }
            for model in try context.fetch(FetchDescriptor<ModelRecord>()) where model.providerID == id {
                context.delete(model)
            }
        }
    }

    // MARK: - Models

    public func fetchModels() async throws -> [AIModel] {
        try await executor.perform { context in
            let descriptor = FetchDescriptor<ModelRecord>(
                sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.displayName)]
            )
            return try context.fetch(descriptor).map(\.domain)
        }
    }

    public func saveModels(_ models: [AIModel]) async throws {
        try await executor.perform { context in
            try Self.upsert(models, in: context)
        }
    }

    private static func upsert(_ models: [AIModel], in context: ModelContext) throws {
        for model in models {
            let key = model.id.key
            var descriptor = FetchDescriptor<ModelRecord>(predicate: #Predicate { $0.key == key })
            descriptor.fetchLimit = 1
            if let existing = try context.fetch(descriptor).first {
                existing.apply(model)
            } else {
                context.insert(ModelRecord(model))
            }
        }
    }

    public func deleteModels(providerID: UUID) async throws {
        try await executor.perform { context in
            for record in try context.fetch(FetchDescriptor<ModelRecord>()) where record.providerID == providerID {
                context.delete(record)
            }
        }
    }

    public func deleteModel(_ id: ModelIdentifier) async throws {
        try await executor.perform { context in
            let key = id.key
            var descriptor = FetchDescriptor<ModelRecord>(predicate: #Predicate { $0.key == key })
            descriptor.fetchLimit = 1
            if let record = try context.fetch(descriptor).first {
                context.delete(record)
            }
        }
    }

    // MARK: - Assistants

    public func fetchAssistants() async throws -> [AssistantProfile] {
        try await executor.perform { context in
            let descriptor = FetchDescriptor<AssistantRecord>(sortBy: [SortDescriptor(\.sortOrder)])
            return try context.fetch(descriptor).map(\.domain)
        }
    }

    public func saveAssistant(_ assistant: AssistantProfile) async throws {
        try await executor.perform { context in
            let id = assistant.id
            var descriptor = FetchDescriptor<AssistantRecord>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            if let existing = try context.fetch(descriptor).first {
                existing.apply(assistant)
            } else {
                context.insert(AssistantRecord(assistant))
            }
            if assistant.isDefault {
                for record in try context.fetch(FetchDescriptor<AssistantRecord>()) where record.id != assistant.id {
                    record.isDefault = false
                }
            }
        }
    }

    public func deleteAssistant(id: UUID) async throws {
        try await executor.perform { context in
            let id = id
            var descriptor = FetchDescriptor<AssistantRecord>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            if let record = try context.fetch(descriptor).first {
                context.delete(record)
            }
        }
    }

    // MARK: - Bulk

    public func replaceAll(
        providers: [APIProvider],
        models: [AIModel],
        assistants: [AssistantProfile]
    ) async throws {
        try await executor.perform { context in
            let providerIDs = Set(providers.map(\.id))
            let modelKeys = Set(models.map(\.id.key))
            let assistantIDs = Set(assistants.map(\.id))
            for record in try context.fetch(FetchDescriptor<ProviderRecord>()) where !providerIDs.contains(record.id) {
                context.delete(record)
            }
            for record in try context.fetch(FetchDescriptor<ModelRecord>()) where !modelKeys.contains(record.key) {
                context.delete(record)
            }
            for record in try context.fetch(FetchDescriptor<AssistantRecord>()) where !assistantIDs.contains(record.id) {
                context.delete(record)
            }
            for provider in providers {
                if let existing = try Self.providerRecord(provider.id, in: context) {
                    existing.apply(provider)
                } else {
                    context.insert(ProviderRecord(provider))
                }
            }
            for model in models {
                let key = model.id.key
                var descriptor = FetchDescriptor<ModelRecord>(predicate: #Predicate { $0.key == key })
                descriptor.fetchLimit = 1
                if let existing = try context.fetch(descriptor).first {
                    existing.apply(model)
                } else {
                    context.insert(ModelRecord(model))
                }
            }
            for assistant in assistants {
                let id = assistant.id
                var descriptor = FetchDescriptor<AssistantRecord>(predicate: #Predicate { $0.id == id })
                descriptor.fetchLimit = 1
                if let existing = try context.fetch(descriptor).first {
                    existing.apply(assistant)
                } else {
                    context.insert(AssistantRecord(assistant))
                }
            }
        }
    }

    public func deleteAll() async throws {
        try await executor.perform { context in
            for record in try context.fetch(FetchDescriptor<ProviderRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<ModelRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<AssistantRecord>()) { context.delete(record) }
        }
    }

    private static func providerRecord(_ id: UUID, in context: ModelContext) throws -> ProviderRecord? {
        var descriptor = FetchDescriptor<ProviderRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}
