import SwiftUI

struct EditModelView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @State private var model: AIModel
    @State private var temperature: String
    @State private var topP: String
    @State private var maxTokens: String
    @State private var saving = false
    @State private var error: String?

    init(model: AIModel) {
        _model = State(initialValue: model)
        _temperature = State(initialValue: model.parameterOverrides.temperature.map { String($0) } ?? "")
        _topP = State(initialValue: model.parameterOverrides.topP.map { String($0) } ?? "")
        _maxTokens = State(initialValue: model.parameterOverrides.maxTokens.map { String($0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("模型") {
                    Text(model.modelID).foregroundStyle(.secondary)
                    TextField("显示名称", text: $model.displayName)
                    Stepper("排序位置 \(model.sortOrder)", value: $model.sortOrder, in: 0...10_000)
                }
                Section {
                    TextField("Temperature", text: $temperature).keyboardType(.decimalPad)
                    TextField("Top P", text: $topP).keyboardType(.decimalPad)
                    TextField("最大输出", text: $maxTokens).keyboardType(.numberPad)
                } header: {
                    Text("模型参数")
                } footer: {
                    Text("留空时沿用服务设置。")
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .disabled(saving)
            .navigationTitle("编辑模型")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(saving)
                }
            }
        }
    }

    private func save() {
        let name = model.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            error = "请填写显示名称。"
            return
        }
        let customTemperature = Double(temperature.replacingOccurrences(of: ",", with: "."))
        let customTopP = Double(topP.replacingOccurrences(of: ",", with: "."))
        let customMaxTokens = Int(maxTokens)
        guard temperature.isEmpty || customTemperature.map({ (0...2).contains($0) }) == true,
              topP.isEmpty || customTopP.map({ (0...1).contains($0) }) == true,
              maxTokens.isEmpty || customMaxTokens.map({ $0 > 0 }) == true else {
            error = "Temperature 需为 0–2，Top P 需为 0–1，最大输出需为正整数。"
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                model.displayName = name
                model.parameterOverrides.temperature = customTemperature
                model.parameterOverrides.topP = customTopP
                model.parameterOverrides.maxTokens = customMaxTokens
                model.modifiedAt = Date()
                try await container.configurationStore.saveModels([model])
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
