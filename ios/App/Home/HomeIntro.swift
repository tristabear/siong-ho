import SwiftUI

enum Brand {
    static let romanized = "siōng-hó"
}

/// The top of the home screen: the brand, what the app is, and one fact.
struct HomeHero: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image("Logo")
                    .resizable()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("上好").font(.title2.weight(.bold))
                    Text(Brand.romanized).font(.body).foregroundStyle(Theme.muted)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("台灣華語上好的字幕工具")
                    .font(.title.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("幫你上好字幕，精準逐字配對時間軸。")
                    .font(.body)
                    .foregroundStyle(Theme.text.opacity(0.8))
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// The guide from the web landing page, as list sections: 怎麼運作 (caption
/// last, then four steps) and the three facts about recognition, line
/// length and cost. Shown in full on the home screen until the first
/// project exists, then on its own page.
struct GuideSections: View {
    static let steps = [
        "影片剪輯完成之後再上傳",
        "生成逐字稿",
        "手機編輯校對、分段換行",
        "匯出標準 SRT 字幕檔，在「有影」用「匯入字幕檔」調整樣式",
    ]

    var body: some View {
        Section {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    StepNumber(number: i + 1)
                        .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 5 }
                    Text(step).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("怎麼運作")
        } footer: {
            Text("建議把「上字幕」排在剪輯的最後一步，時間軸會對應到最後成果，避免剪輯內容後，字幕跟著跑掉。")
        }

        Section("說明") {
            fact("辨識與校正", "OpenAI 的 GPT Transcribe 模型負責語音轉文字，並特別針對台灣用語修正；斷詞則交由中研院 CKIP 系統校正。")
            fact("編輯預設", "工具建議每行最多 6 個字，避免字幕一次塞太多字，只會紅字提醒、不會強制，字數上限標準也可以自行調整。")
            fact("費用", "不需要伺服器，對時間和斷行都在手機上完成；OpenAI 的辨識費用由使用者自行負擔（自備金鑰），一分鐘的音檔大約是 0.19 台幣 ฅ^•ﻌ•^ฅ")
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
            .navigationTitle("怎麼運作")
            .navigationBarTitleDisplayMode(.inline)
    }
}
