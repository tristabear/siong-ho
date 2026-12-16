import SwiftUI

enum Brand {
    static let romanized = "siōng-hó"
}

/// The top of the home screen. The headline already says 上好, so the brand
/// line above it is only the icon and the romanization.
struct HomeHero: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image("Logo")
                    .resizable()
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text(Brand.romanized)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .accessibilityLabel("上好 \(Brand.romanized)")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("上好的字幕工具")
                    .font(.title.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("精準上好台灣華語字幕")
                    .font(.body)
                    .foregroundStyle(Theme.text.opacity(0.8))
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// The guide from the web landing page, as list sections: 使用方式 (caption
/// last, then four steps) and the three facts about recognition, line
/// length and cost. Shown in full on the home screen until the first
/// project exists, then on its own page.
struct GuideSections: View {
    /// Each step, with an optional note under it.
    static let steps: [(String, String?)] = [
        ("先在剪輯 App 完成影片剪輯", "剪輯若在新增字幕後變動，時間軸會對不上。"),
        ("新增字幕，產生逐字稿", nil),
        ("校對文字，調整斷行與分段", nil),
        ("匯出 SRT 檔，匯入剪輯 App", "在剪輯 App 調整字幕樣式，例如「有影」。"),
    ]

    var body: some View {
        Section {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    StepNumber(number: i + 1)
                        .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 5 }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.0).fixedSize(horizontal: false, vertical: true)
                        if let note = step.1 {
                            Text(note).font(.subheadline).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("使用方式")
        }

        Section("關於") {
            fact("辨識與校正", "語音由 OpenAI GPT Transcribe 轉為文字，並針對台灣用語修正；斷詞由中研院 CKIP 處理。")
            fact("每行字數", "建議每行最多 6 個字。超過時以紅字提示，但不會強制；上限可自行調整。")
            fact("費用", "時間軸與斷行都在 iPhone 上完成，不需伺服器。轉文字使用你自己的 OpenAI API 金鑰，每分鐘約 NT$0.19。")
        }
    }

    private func fact(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(Theme.text.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

/// The guide on its own page, once there are projects to show first.
struct GuideView: View {
    var body: some View {
        List { GuideSections() }
            .listStyle(.insetGrouped)
            .themedList()
            .navigationTitle("使用說明")
            .navigationBarTitleDisplayMode(.inline)
    }
}
