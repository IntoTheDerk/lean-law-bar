import LeanLawBarCore
import SwiftUI

struct PromptsTabView: View {
    @ObservedObject var controller: AppController
    @State private var selectedRole: PromptRole = .crossFamilyJudge
    @State private var previewProvider: ProviderID = .gemini
    @State private var isPreviewMode: Bool = false
    @State private var draftText: String = ""
    @State private var saveBanner: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("Role", selection: $selectedRole) {
                    ForEach(PromptRole.allCases) { role in
                        Text(role.displayName).tag(role)
                    }
                }
                .labelsHidden()

                if controller.isPromptCustomized(selectedRole) {
                    Text("Custom")
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.15), in: Capsule())
                        .foregroundStyle(.blue)
                }

                Spacer()

                Picker("", selection: $isPreviewMode) {
                    Text("Edit").tag(false)
                    Text("Preview").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 130)
            }

            Text(selectedRole.description)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if isPreviewMode {
                HStack {
                    Text("Preview as:")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $previewProvider) {
                        ForEach(ProviderID.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Spacer()
                }

                ScrollView {
                    Text(controller.previewPrompt(for: selectedRole, provider: previewProvider))
                        .font(.system(size: 10.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
            } else {
                Text("Vars: {{block_id}} {{block_title}} {{model_family}} {{branch_name}} {{areas}} {{jurisdictions}} {{shared_rules}} {{advisor_guidance}}")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                TextEditor(text: $draftText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .padding(4)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1)))
            }

            HStack(spacing: 6) {
                if !isPreviewMode {
                    Button("Save") {
                        controller.savePrompt(draftText, for: selectedRole)
                        saveBanner = "Saved \(selectedRole.filename)"
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Reset") {
                        controller.resetPrompt(for: selectedRole)
                        draftText = controller.promptText(for: selectedRole)
                        saveBanner = "Reset to default"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!controller.isPromptCustomized(selectedRole))
                }

                Button("Open in Editor") {
                    controller.openPromptInEditor(for: selectedRole)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Folder") {
                    controller.openPromptsFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                if let saveBanner {
                    Text(saveBanner)
                        .font(.system(size: 10))
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .onAppear {
            draftText = controller.promptText(for: selectedRole)
        }
        .onChange(of: selectedRole) { newRole in
            draftText = controller.promptText(for: newRole)
            saveBanner = nil
        }
    }
}
