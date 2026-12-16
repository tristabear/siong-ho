import SiongHoCore
import SwiftUI

/// First-run key entry. The wording follows the web app's ApiKeyGate, plus
/// an explicit agreement that audio goes to OpenAI.
struct APIKeyCard: View {
    @Environment(AppModel.self) private var app
    @State private var draft = ""
    @State private var showHelp = false

    var body: some View {
        Card {
            Text("設定 OpenAI API 金鑰").font(.headline)
            Text("上好使用 OpenAI（和 ChatGPT 同一間公司）的「語音轉文字」服務。使用你自己的通行碼（API 金鑰），費用會直接由你的 OpenAI 帳號扣款，大約一分鐘只需 0.19 台幣 ᯠ_   ̫ _ᯄ")
                .font(.subheadline).foregroundStyle(Theme.muted)
                .lineSpacing(4)
                .padding(.bottom, 4)
            Label {
                Text("金鑰只存在這支手機的鑰匙圈裡，不會傳給我們，也不會同步到其他裝置。換手機時需要重新輸入。")
            } icon: {
                Image(systemName: "lock.fill")
            }
            .font(.subheadline).foregroundStyle(Theme.muted)

            SecureField("sk-proj-…", text: $draft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))

            DisclosureGroup("怎麼取得金鑰？", isExpanded: $showHelp) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. 前往 platform.openai.com/api-keys，用 Google、Microsoft 等帳號或電子郵件註冊。")
                    Text("2. 新帳號會請你命名一個組織（Organization）與專案（Project），並選擇方案——選「Free」即可。")
                    Text("3. 系統會自動建立一組金鑰並顯示出來，請即！刻！複製它（以 sk- 開頭），貼到上方欄位。金鑰只會顯示一次。")
                    Text("之後如果額度用完，可以在 OpenAI 的「Billing（帳務）」加值。")
                    Link("打開 platform.openai.com/api-keys", destination: URL(string: "https://platform.openai.com/api-keys")!)
                }
                .font(.subheadline).foregroundStyle(Theme.muted)
                .padding(.top, 8)
            }
            .font(.subheadline)

            Text("按下「同意並儲存」，代表你同意：每次做字幕時，影片的**聲音**會用你的金鑰傳送到 OpenAI 轉成文字。影片畫面不會上傳，對時間和斷行都在手機上完成。")
                .font(.footnote).foregroundStyle(Theme.muted)

            Button("同意並儲存") { app.saveAPIKey(draft) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!OpenAITranscriber.looksLikeKey(draft))
        }
    }
}

/// The one-time model download.
struct ModelCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Card {
            switch app.models.state {
            case .checking, .preparing:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在準備辨識模型…").font(.subheadline).foregroundStyle(Theme.muted)
                }
            case .downloading(let fraction):
                Text("正在下載辨識模型").font(.headline)
                ProgressView(value: fraction)
                Text("\(Int(fraction * 100))%・約 \(ModelStore.approximateDownloadMB) MB，下載時請保持 app 開著。")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            case .missing, .failed:
                Text("下載辨識模型").font(.headline)
                Text("對時間和斷行的模型會在你的手機上執行，第一次使用需要下載一次，約 \(ModelStore.approximateDownloadMB) MB。建議連上 Wi‑Fi。")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if case .failed(let message) = app.models.state {
                    Notice(kind: .danger, text: Text(message))
                }
                Button("開始下載") { Task { await app.models.download() } }
                    .buttonStyle(PrimaryButtonStyle())
            case .ready:
                EmptyView()
            }
        }
    }
}
