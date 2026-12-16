import SiongHoCore
import SwiftUI

/// First launch: what the app does, then the OpenAI key. Shown until a key
/// is saved.
struct OnboardingView: View {
    var body: some View {
        NavigationStack {
            WelcomePage()
        }
        .background(Theme.canvas.ignoresSafeArea())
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
                    Text(Brand.romanized).font(.headline).foregroundStyle(Theme.muted)
                    Text("上好的字幕工具").font(.largeTitle.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("幫你精準上好台灣華語字幕")
                        .font(.body).foregroundStyle(Theme.text.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 32)

                VStack(alignment: .leading, spacing: 22) {
                    FeatureRow(icon: "waveform", title: "逐字時間軸",
                               text: "每個字都對齊聲音，而非以整句平均推算。")
                    FeatureRow(icon: "text.word.spacing", title: "CKIP 斷詞與斷行",
                               text: "詞語不會被拆成兩行，斷行停在自然的位置。")
                    FeatureRow(icon: "lock.shield", title: "免登入",
                               text: "專案與詞彙只儲存在這部 iPhone 上。")
                    FeatureRow(icon: "square.and.arrow.up", title: "匯出 SRT",
                               text: "校對完成後匯出，在剪輯 App 中使用。")
                }
                .padding(.horizontal, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas.ignoresSafeArea())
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
                Text("上好使用 OpenAI 的語音轉文字服務。請輸入API 金鑰；費用由你的 OpenAI 帳號支付，每分鐘約 NT$0.19。")
                    .lineSpacing(3)
                    .padding(.bottom, 4)
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
            }
            .listRowBackground(Theme.surface)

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
                    Text("金鑰應以「sk-」開頭。").font(.footnote).foregroundStyle(Theme.dangerText)
                }
            } header: {
                Text("API 金鑰")
            } footer: {
                Label("金鑰僅儲存在這部 iPhone 的鑰匙圈中，不會傳送給開發者，也不會同步到其他裝置。",
                      systemImage: "lock.fill")
            }
            .listRowBackground(Theme.surface)

            Section("取得 API 金鑰") {
                Step(number: 1, text: "前往 [platform.openai.com/api-keys](https://platform.openai.com/api-keys)，以 Google、Microsoft 帳號或電子郵件註冊。")
                Step(number: 2, text: "依指示建立組織（Organization）與專案（Project），方案選擇「Free」。")
                Step(number: 3, text: "複製系統產生的金鑰（以「sk-」開頭）並貼到上方。金鑰只會顯示一次。")
                Step(number: 4, text: "額度用完時，可在 [OpenAI 帳務頁面](https://platform.openai.com/settings/organization/billing/overview)儲值。")
                Link(destination: URL(string: "https://platform.openai.com/api-keys")!) {
                    Label("前往 OpenAI 金鑰頁面", systemImage: "arrow.up.right.square")
                }
            }
            .listRowBackground(Theme.surface)

            Section {
                Text("點選「同意並儲存」即表示你同意：每次新增字幕時，影片的音訊會使用你的金鑰傳送至 OpenAI 轉為文字。影片畫面不會上傳，時間軸與斷行皆在 iPhone 上處理。請參閱 [OpenAI 隱私權政策](https://openai.com/policies/privacy-policy)。")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            .listRowBackground(Theme.surface)
        }
        .tint(Theme.accent)
        .themedList()
        .navigationTitle(isOnboarding ? "API 金鑰" : "更換金鑰")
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
                Button("下載模型（約 \(ModelStore.approximateDownloadText)）") { Task { await app.models.download() } }
                    .buttonStyle(PrimaryButtonStyle())
            case .ready:
                EmptyView()
            }
        }
        .padding(.vertical, 6)
    }

    private var title: String {
        switch app.models.state {
        case .checking, .preparing: "正在準備模型…"
        case .downloading(let f): "正在下載模型・\(Int(f * 100))%"
        default: "下載辨識模型"
        }
    }

    private var detail: String {
        switch app.models.state {
        case .downloading: "下載期間請保持 App 開啟。"
        case .checking, .preparing: "首次準備需要一些時間。"
        default: "時間軸與斷行模型在 iPhone 上執行，只需下載一次。建議使用 Wi‑Fi。"
        }
    }
}
