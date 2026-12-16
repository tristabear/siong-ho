import SiongHoCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var changingKey = false
    @State private var draft = ""
    @State private var confirmRemoveModels = false

    var body: some View {
        NavigationStack {
            Form {
                Section("OpenAI API 金鑰") {
                    if app.hasAPIKey {
                        Text("已設定。金鑰只存在這支手機上。").foregroundStyle(Theme.muted)
                        Button("更換金鑰") { changingKey = true }
                        Button("清除金鑰", role: .destructive) { app.clearAPIKey() }
                    } else {
                        Text("尚未設定。").foregroundStyle(Theme.muted)
                    }
                }

                Section {
                    switch app.models.state {
                    case .ready:
                        Text("已下載，在手機上執行。").foregroundStyle(Theme.muted)
                        Button("刪除模型（約 \(ModelStore.approximateDownloadMB) MB）", role: .destructive) {
                            confirmRemoveModels = true
                        }
                    default:
                        Text("尚未下載。").foregroundStyle(Theme.muted)
                    }
                } header: {
                    Text("辨識模型")
                } footer: {
                    Text("對時間：wav2vec2（jonatasgrosman/wav2vec2-large-xlsr-53-chinese-zh-cn）。斷詞與詞性：中研院 CKIP Transformers（bert-base）。")
                }

                Section("隱私") {
                    Text("影片畫面不會離開你的手機。每次做字幕時，只有聲音會用你的金鑰傳送到 OpenAI 轉成文字。對時間、斷詞、斷行、你的專案與詞彙，都只存在這支手機上，沒有帳號、也沒有我們的伺服器。")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .alert("更換 API 金鑰", isPresented: $changingKey) {
                SecureField("sk-proj-…", text: $draft)
                Button("取消", role: .cancel) { draft = "" }
                Button("儲存") {
                    app.saveAPIKey(draft)
                    draft = ""
                }
            }
            .confirmationDialog("刪除模型後，要做字幕時需要重新下載。", isPresented: $confirmRemoveModels,
                                titleVisibility: .visible) {
                Button("刪除模型", role: .destructive) { app.models.remove() }
            }
        }
    }
}
