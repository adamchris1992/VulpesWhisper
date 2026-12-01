import SwiftData
import SwiftUI

/// On-device CoreML model manager, behavior toggles, and custom vocabulary replacement rules.
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VocabularyRule.createdAt) private var vocabularyRules: [VocabularyRule]

    @Bindable var settings: AppSettings
    let modelManager: WhisperModelManager
    let onModelSelected: () -> Void

    @State private var isShowingAddRule = false
    @State private var newFindText = ""
    @State private var newReplaceText = ""
    @State private var newCaseSensitive = false

    var body: some View {
        NavigationStack {
            ZStack {
                VulpesTheme.canvas.ignoresSafeArea()

                List {
                    modelsSection
                    behaviorSection
                    vocabularySection
                    privacySection
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Models & Settings")
            .sheet(isPresented: $isShowingAddRule) {
                addVocabularyRuleSheet
            }
        }
    }

    // MARK: - Models Section

    private var modelsSection: some View {
        Section {
            if let error = modelManager.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(VulpesTheme.statusError)
                    .listRowBackground(VulpesTheme.card)
            }

            ForEach(WhisperModelSpec.curated) { spec in
                modelRow(for: spec)
                    .listRowBackground(VulpesTheme.card)
                    .listRowSeparatorTint(VulpesTheme.border)
            }
        } header: {
            Text("On-Device CoreML Models")
        } footer: {
            Text("Models download once from argmaxinc/whisperkit-coreml and run 100% locally on Apple Neural Engine.")
        }
    }

    private func modelRow(for spec: WhisperModelSpec) -> some View {
        let isDownloaded = modelManager.isDownloaded(spec.id)
        let isDownloading = modelManager.activeDownloads.contains(spec.id)
        let isSelected = settings.selectedModelVariant == spec.id
        let progress = modelManager.downloadProgress[spec.id] ?? 0
        let diskSize = modelManager.diskSizes[spec.id] ?? spec.estimatedSizeLabel

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(spec.displayName)
                            .font(.headline)
                            .foregroundStyle(VulpesTheme.textPrimary)

                        if isSelected && isDownloaded {
                            Text("ACTIVE")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(VulpesTheme.accent))
                        }
                    }

                    Text(spec.deviceTag)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(VulpesTheme.accentHighlight)
                }

                Spacer()

                Text(diskSize)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(VulpesTheme.textMuted)
            }

            Text(spec.summary)
                .font(.caption)
                .foregroundStyle(VulpesTheme.textSecondary)

            if isDownloading {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: progress)
                        .tint(VulpesTheme.accent)
                    Text("Downloading… \(Int(progress * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(VulpesTheme.textMuted)
                }
            } else {
                HStack(spacing: 10) {
                    if isDownloaded {
                        Button {
                            settings.selectedModelVariant = spec.id
                            onModelSelected()
                        } label: {
                            Text(isSelected ? "Selected" : "Use Model")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isSelected ? VulpesTheme.textMuted : .black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(isSelected ? VulpesTheme.pill : VulpesTheme.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSelected)

                        Spacer()

                        Button(role: .destructive) {
                            modelManager.deleteModel(spec)
                        } label: {
                            Label("Delete", systemImage: "trash")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(VulpesTheme.statusError)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            Task {
                                await modelManager.downloadModel(spec)
                                if modelManager.isDownloaded(spec.id) {
                                    settings.selectedModelVariant = spec.id
                                    onModelSelected()
                                }
                            }
                        } label: {
                            Label("Download (\(spec.estimatedSizeLabel))", systemImage: "arrow.down.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(VulpesTheme.accent))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Behavior Section

    private var behaviorSection: some View {
        Section("Behavior & Language") {
            Picker("Language Preference", selection: $settings.selectedLanguage) {
                ForEach(WhisperLanguage.supported) { lang in
                    Text(lang.name).tag(lang.code)
                }
            }
            .listRowBackground(VulpesTheme.card)

            Toggle("Auto-Copy on Stop", isOn: $settings.autoCopyOnStop)
                .tint(VulpesTheme.accent)
                .listRowBackground(VulpesTheme.card)

            Toggle("Keep Screen Awake", isOn: $settings.keepScreenAwake)
                .tint(VulpesTheme.accent)
                .listRowBackground(VulpesTheme.card)

            Toggle("Retain Audio for History", isOn: $settings.retainAudioForHistory)
                .tint(VulpesTheme.accent)
                .listRowBackground(VulpesTheme.card)

            Toggle("Show Diagnostics HUD", isOn: $settings.showDiagnosticHUD)
                .tint(VulpesTheme.accent)
                .listRowBackground(VulpesTheme.card)

            Toggle("Control Mode (Record → File)", isOn: $settings.useFileControlMode)
                .tint(VulpesTheme.accent)
                .listRowBackground(VulpesTheme.card)
        }
    }

    // MARK: - Vocabulary Section

    private var vocabularySection: some View {
        Section {
            ForEach(vocabularyRules) { rule in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(rule.findText)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(VulpesTheme.textPrimary)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(VulpesTheme.accent)
                            Text(rule.replaceText)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(VulpesTheme.accentHighlight)
                        }
                        if rule.isCaseSensitive {
                            Text("Case-sensitive")
                                .font(.caption2)
                                .foregroundStyle(VulpesTheme.textMuted)
                        }
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { rule.isEnabled },
                        set: { newValue in
                            rule.isEnabled = newValue
                            try? modelContext.save()
                        }
                    ))
                    .labelsHidden()
                    .tint(VulpesTheme.accent)
                }
                .listRowBackground(VulpesTheme.card)
            }
            .onDelete(perform: deleteVocabularyRules)

            Button {
                newFindText = ""
                newReplaceText = ""
                newCaseSensitive = false
                isShowingAddRule = true
            } label: {
                Label("Add Replacement Rule", systemImage: "plus.circle.fill")
                    .foregroundStyle(VulpesTheme.accent)
            }
            .listRowBackground(VulpesTheme.card)
        } header: {
            Text("Custom Vocabulary / Replacements")
        } footer: {
            Text("Rules are applied automatically after live or file transcription finishes.")
        }
    }

    private var privacySection: some View {
        Section("Privacy") {
            HStack {
                Label("100% On-Device Inference", systemImage: "lock.shield.fill")
                    .foregroundStyle(VulpesTheme.statusReady)
                Spacer()
                Text("Zero Cloud")
                    .font(.caption.monospaced())
                    .foregroundStyle(VulpesTheme.textMuted)
            }
            .listRowBackground(VulpesTheme.card)
        }
    }

    private var addVocabularyRuleSheet: some View {
        NavigationStack {
            ZStack {
                VulpesTheme.canvas.ignoresSafeArea()

                Form {
                    Section("Replacement") {
                        TextField("Find (e.g. whisper kit)", text: $newFindText)
                        TextField("Replace with (e.g. WhisperKit)", text: $newReplaceText)
                        Toggle("Case-Sensitive", isOn: $newCaseSensitive)
                            .tint(VulpesTheme.accent)
                    }
                    .listRowBackground(VulpesTheme.card)
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("New Vocabulary Rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isShowingAddRule = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmedFind = newFindText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmedFind.isEmpty else { return }
                        let rule = VocabularyRule(
                            findText: trimmedFind,
                            replaceText: newReplaceText,
                            isCaseSensitive: newCaseSensitive
                        )
                        modelContext.insert(rule)
                        try? modelContext.save()
                        isShowingAddRule = false
                    }
                    .foregroundStyle(VulpesTheme.accent)
                    .disabled(newFindText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func deleteVocabularyRules(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(vocabularyRules[index])
        }
        try? modelContext.save()
    }
}
