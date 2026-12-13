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
        VStack(alignment: .leading, spacing: 9) {
            BrandCard(padding: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Picker("Role", selection: $selectedRole) {
                            ForEach(PromptRole.allCases) { role in
                                Text(role.displayName).tag(role)
                            }
                        }
                        .labelsHidden()

                        if controller.isPromptCustomized(selectedRole) {
                            BrandPill(
                                text: "Custom",
                                foreground: BrandTheme.overrideBlue,
                                background: BrandTheme.overrideBlue.opacity(0.14),
                                border: BrandTheme.overrideBlue.opacity(0.28)
                            )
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
                        .foregroundStyle(BrandTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if isPreviewMode {
                HStack {
                    Text("Preview as:")
                        .font(.system(size: 10.5))
                        .foregroundStyle(BrandTheme.inkSoft)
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
                        .foregroundStyle(BrandTheme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                }
                .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(BrandTheme.line))
            } else {
                Text("Vars: {{block_id}} {{block_title}} {{model_family}} {{branch_name}} {{target_repo}} {{brief_url}} {{statement_hash}} {{finding_issue}} {{assignment_reason}} {{areas}} {{jurisdictions}} {{shared_rules}} {{advisor_guidance}}")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(BrandTheme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)

                TextEditor(text: $draftText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(BrandTheme.line))
            }

            HStack(spacing: 6) {
                if !isPreviewMode {
                    Button("Save") {
                        controller.savePrompt(draftText, for: selectedRole)
                        saveBanner = "Saved \(selectedRole.filename)"
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BrandTheme.crimsonFill)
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
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(BrandTheme.emeraldText)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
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
