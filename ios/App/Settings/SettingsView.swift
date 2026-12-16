import SiongHoCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemoveModels = false
    @State private var confirmClearKey = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if app.hasAPIKey {
                        HStack {
                            Text("狀態")
                            Spacer()
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                            Text("已設定").foregroundStyle(Theme.muted)
                        }
                    }
                    NavigationLink("更換金鑰") { KeySetupView() }
                    Link(destination: URL(string: "https://platform.openai.com/usage")!) {
                        linkLabel("用量與費用", icon: "chart.bar")
                    }
                    Link(destination: URL(string: "https://platform.openai.com/settings/organization/billing/overview")!) {
                        linkLabel("帳務與儲值", icon: "creditcard")
                    }
                    if app.hasAPIKey {
                        Button("清除金鑰", role: .destructive) { confirmClearKey = true }
                    }
                } header: {
                    Text("OpenAI API 金鑰")
                } footer: {
                    Text("金鑰僅儲存在這部 iPhone 的鑰匙圈中。")
                }
                .listRowBackground(Theme.surface)

                Section {
                    LabeledContent("狀態") {
                        Text(app.models.state == .ready ? "已下載" : "尚未下載").foregroundStyle(Theme.muted)
                    }
                    if app.models.state == .ready {
                        Button("刪除模型（約 \(ModelStore.approximateDownloadText)）", role: .destructive) {
                            confirmRemoveModels = true
                        }
                    }
                } header: {
                    Text("辨識模型")
                } footer: {
                    Text("時間軸：[wav2vec2 中文模型](https://huggingface.co/jonatasgrosman/wav2vec2-large-xlsr-53-chinese-zh-cn)。斷詞與詞性：[中研院 CKIP Transformers](https://github.com/ckiplab/ckip-transformers)。兩者皆在 iPhone 上執行。")
                }
                .listRowBackground(Theme.surface)

                Section {
                    Text("影片畫面不會離開這部 iPhone。新增字幕時，只有音訊會使用你的金鑰傳送至 OpenAI 轉為文字。時間軸、斷詞、斷行、專案與詞彙都只儲存在這部 iPhone 上，不需帳號，也沒有開發者的伺服器。")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    Link(destination: URL(string: "https://openai.com/policies/privacy-policy")!) {
                        linkLabel("OpenAI 隱私權政策", icon: "hand.raised")
                    }
                } header: {
                    Text("隱私")
                }
                .listRowBackground(Theme.surface)

                Section {
                    LabeledContent("版本", value: Self.version)
                } header: {
                    Text("關於上好")
                }
                .listRowBackground(Theme.surface)
            }
            .tint(Theme.accent)
            .themedList()
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.fontWeight(.semibold) }
            }
            .confirmationDialog("清除後，新增字幕前需要重新輸入金鑰。", isPresented: $confirmClearKey,
                                titleVisibility: .visible) {
                Button("清除金鑰", role: .destructive) { app.clearAPIKey(); dismiss() }
            }
            .confirmationDialog("刪除後，新增字幕前需要重新下載模型。", isPresented: $confirmRemoveModels,
                                titleVisibility: .visible) {
                Button("刪除模型", role: .destructive) { app.models.remove() }
            }
        }
    }

    private func linkLabel(_ title: String, icon: String) -> some View {
        HStack {
            Label {
                Text(title).foregroundStyle(Theme.text)
            } icon: {
                Image(systemName: icon).foregroundStyle(Theme.accent)
            }
            Spacer()
            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short)（\(build)）"
    }
}
