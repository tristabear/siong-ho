import SwiftUI

/// The top of the home screen, carried over from the web landing page: the
/// brand, how it works (captions are the last step of editing), and what
/// to expect about recognition, line length and cost.
struct HomeHero: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image("Logo")
                    .resizable()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("上好").font(.largeTitle.weight(.bold))
                        Text(Brand.romanized).font(.title3).foregroundStyle(Theme.muted)
                    }
                    Text("台灣華語上好的字幕工具").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                }
            }
            Text("幫你上好字幕，精準逐字配對時間軸。")
                .font(.body).foregroundStyle(Theme.muted)
        }
        .padding(.top, 4)
    }
}

enum Brand {
    static let romanized = "siōng-hó"
}

/// 怎麼運作: the four steps, with the advice to caption last.
struct HowItWorksCard: View {
    private let steps = [
        "影片剪輯完成之後再上傳",
        "生成逐字稿",
        "手機編輯校對、分段換行",
        "匯出標準 SRT 字幕檔，匯入回原本剪輯的 app（如：水啦、CapCut 等）調整樣式",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("怎麼運作").font(.headline)
            Label {
                Text("建議把「上字幕」排在剪輯的最後一步，時間軸會對應到最後成果，避免剪輯內容後，字幕跟著跑掉。")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lightbulb.fill").foregroundStyle(Theme.accent)
            }
            .font(.subheadline)
            .foregroundStyle(Theme.muted)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            Text("\(i + 1)")
                                .font(.footnote.weight(.bold).monospacedDigit())
                                .foregroundStyle(Theme.onBrand)
                                .frame(width: 26, height: 26)
                                .background(Theme.brand, in: Circle())
                            if i < steps.count - 1 {
                                Rectangle().fill(Theme.brand.opacity(0.35)).frame(width: 2).frame(maxHeight: .infinity)
                            }
                        }
                        Text(step)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 3)
                            .padding(.bottom, i < steps.count - 1 ? 14 : 0)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

/// 辨識與校正 / 編輯預設 / 費用, as a swipeable row of cards.
struct InfoCards: View {
    private struct Item: Identifiable {
        let id: String
        let icon: String
        let text: String
    }

    private let items = [
        Item(id: "辨識與校正", icon: "waveform.and.magnifyingglass",
             text: "OpenAI 的 GPT Transcribe 模型負責語音轉文字，並特別針對台灣用語修正；斷詞則交由中研院 CKIP 系統校正。"),
        Item(id: "編輯預設", icon: "textformat.size",
             text: "工具建議每行最多 6 個字，避免字幕一次塞太多字，只會紅字提醒、不會強制，字數上限標準也可以自行調整。"),
        Item(id: "費用", icon: "dollarsign.circle",
             text: "不需要伺服器，對時間和斷行都在手機上完成；OpenAI 的辨識費用由使用者自行負擔（自備金鑰），一分鐘的音檔大約是 0.19 台幣 ฅ^•ﻌ•^ฅ"),
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            IconTile(systemName: item.icon, size: 30)
                            Text(item.id).font(.subheadline.weight(.semibold))
                        }
                        Text(item.text)
                            .font(.footnote).foregroundStyle(Theme.muted)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .frame(width: 270, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 20, for: .scrollContent)
    }
}
