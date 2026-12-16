import SiongHoCore
import SwiftUI

/// First launch: what the app does, then the OpenAI key. Shown until a key
/// is saved.
struct OnboardingView: View {
    var body: some View {
        NavigationStack {
            WelcomePage()
        }
    }
}

private struct WelcomePage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 12) {
                    Image("Logo")
                        .resizable()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("上好").font(.title2.weight(.bold))
                        Text(Brand.romanized).font(.body).foregroundStyle(Theme.muted)
                    }
                    Text("台灣華語上好的字幕工具").font(.largeTitle.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("幫你上好字幕，精準逐字配對時間軸。")
                        .font(.body).foregroundStyle(Theme.text.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 32)

                VStack(alignment: .leading, spacing: 22) {
                    FeatureRow(icon: "waveform", title: "每個字都對好時間",
                               text: "逐字對齊聲音，不是用整句的平均時間去切。")
                    FeatureRow(icon: "text.word.spacing", title: "中研院 CKIP 斷詞斷行",
                               text: "一個詞不會被切到兩行，換行停在自然的地方。")
                    FeatureRow(icon: "lock.shield", title: "不用登入，資料留在手機",
                               text: "專案和詞彙都存在這支手機上，沒有帳號也沒有我們的伺服器。")
                    FeatureRow(icon: "square.and.arrow.up", title: "修改後匯出 SRT",
                               text: "直接在手機上改字、斷段，匯出給剪輯軟體。")
                }
                .padding(.horizontal, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(Theme.canvas)
        .safeAreaInset(edge: .bottom) {
            NavigationLink { KeySetupView(isOnboarding: true) } label: { Text("設定 API 金鑰") }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(Theme.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct FeatureRow: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            IconTile(systemName: icon, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Theme.text.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Entering (or changing) the OpenAI key, with the agreement that audio
/// goes to OpenAI. Used in onboarding and from Settings.
struct KeySetupView: View {
    var isOnboarding = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var valid: Bool { OpenAITranscriber.looksLikeKey(draft.trimmingCharacters(in: .whitespacesAndNewlines)) }

    var body: some View {
        Form {
            Section {
                Text("上好使用 OpenAI（和 ChatGPT 同一間公司）的「語音轉文字」服務。使用你自己的通行碼（API 金鑰），費用會直接由你的 OpenAI 帳號扣款，大約一分鐘只需 0.19 台幣 ᯠ_   ̫ _ᯄ")
                    .lineSpacing(3)
                    .padding(.bottom, 4)
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
            }

            Section {
                HStack {
                    SecureField("sk-proj-…", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .focused($focused)
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { draft = first.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.accent)
                }
                if !draft.isEmpty && !valid {
                    Text("金鑰應該以 sk- 開頭。").font(.footnote).foregroundStyle(Theme.dangerText)
                }
            } header: {
                Text("你的 API 金鑰")
            } footer: {
                Label("金鑰只存在這支手機的鑰匙圈裡，不會傳給我們，也不會同步到其他裝置。換手機時需要重新輸入。",
                      systemImage: "lock.fill")
            }

            Section("怎麼取得金鑰") {
                Step(number: 1, text: "前往 [platform.openai.com/api-keys](https://platform.openai.com/api-keys)，用 Google、Microsoft 等帳號或電子郵件註冊。")
                Step(number: 2, text: "新帳號會請你命名一個組織（Organization）與專案（Project），並選擇方案——選「Free」即可。")
                Step(number: 3, text: "系統會自動建立一組金鑰並顯示出來，請**立刻**複製它（以 sk- 開頭），貼到上面。金鑰只會顯示一次。")
                Step(number: 4, text: "之後如果額度用完，可以在 [OpenAI 的帳務頁面](https://platform.openai.com/settings/organization/billing/overview)加值。")
                Link(destination: URL(string: "https://platform.openai.com/api-keys")!) {
                    Label("打開 OpenAI 金鑰頁面", systemImage: "arrow.up.right.square")
                }
            }

            Section {
                Text("按下「同意並儲存」，代表你同意：每次做字幕時，影片的**聲音**會用你的金鑰傳送到 OpenAI 轉成文字。影片畫面不會上傳，對時間和斷行都在手機上完成。詳見 [OpenAI 隱私權政策](https://openai.com/policies/privacy-policy)。")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
        }
        .tint(Theme.accent)
        .navigationTitle(isOnboarding ? "設定金鑰" : "更換金鑰")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button("同意並儲存") {
                app.saveAPIKey(draft)
                if !isOnboarding { dismiss() }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!valid)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Theme.canvas)
        }
    }

    private struct Step: View {
        let number: Int
        let text: LocalizedStringKey

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                StepNumber(number: number)
                    .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 5 }
                Text(text).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
    }
}

/// The one-time model download, as a row on the home list.
struct ModelCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: "cpu", size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            switch app.models.state {
            case .checking, .preparing:
                ProgressView().frame(maxWidth: .infinity)
            case .downloading(let fraction):
                ProgressView(value: fraction).tint(Theme.accent)
            case .missing, .failed:
                if case .failed(let message) = app.models.state {
                    Notice(kind: .danger, text: Text(message))
                }
                Button("下載（約 \(String(ModelStore.approximateDownloadMB)) MB）") { Task { await app.models.download() } }
                    .buttonStyle(PrimaryButtonStyle())
            case .ready:
                EmptyView()
            }
        }
        .padding(.vertical, 6)
    }

    private var title: String {
        switch app.models.state {
        case .checking, .preparing: "正在準備辨識模型…"
        case .downloading(let f): "正在下載辨識模型・\(Int(f * 100))%"
        default: "下載辨識模型"
        }
    }

    private var detail: String {
        switch app.models.state {
        case .downloading: "下載時請讓 app 保持開著。"
        case .checking, .preparing: "第一次需要一點時間。"
        default: "對時間和斷行的模型在你的手機上執行，只需要下載一次。建議連上 Wi‑Fi。"
        }
    }
}
