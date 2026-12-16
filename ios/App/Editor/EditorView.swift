import SiongHoCore
import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let timings = model.timings
        let issues = model.issues
        let untimed = issues.filter { $0.kind == .derived }.count
        let misaligned = Set(issues.filter { $0.kind == .maybeMisaligned }.map(\.blockIndex))

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                settings

                if untimed > 0 {
                    Notice(text: Text("有 **\(untimed)** 段字幕在編輯後已沒有原始時間軸，匯出時會沿用前後字幕的時間，並在下方標示為 *推估*。"))
                }
                if !misaligned.isEmpty {
                    Notice(text: Text("有 **\(misaligned.count)** 段字幕在自動對齊時可能被壓縮到不合理的時間內，建議對照影片確認。"))
                }

                ForEach(Array(model.doc.enumerated()), id: \.element.id) { index, block in
                    BlockCardView(model: model, block: block, index: index,
                                  timing: timings[index], maybeMisaligned: misaligned.contains(index))
                }

                Text("按 **換行** 在同一段中換行，行與行之間會出現 **分成兩段**，可把它拆成兩段字幕。在一行開頭按 **刪除鍵** 會併回上一行。這些都沿用原本的時間軸，不會重新計算。")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .padding(.vertical, 8)

                exportButtons
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.canvas)
        .navigationTitle(model.project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: SRTExport(doc: model.doc, name: model.exportBaseName),
                          preview: SharePreview("\(model.exportBaseName).srt")) {
                    Text("匯出 SRT")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
        .onDisappear {
            model.stop()
            model.saveNow()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.saveNow() }
        }
    }

    private var settings: some View {
        HStack {
            Stepper(value: $model.maxChars, in: 1...40) {
                Text("每行最多 **\(model.maxChars)** 字").font(.subheadline)
            }
            .fixedSize()
            Spacer()
            Text("\(model.doc.count) 段字幕" + (model.overLimitCount > 0 ? "・\(model.overLimitCount) 行超過" : ""))
                .font(.footnote).foregroundStyle(model.overLimitCount > 0 ? Theme.dangerText : Theme.muted)
        }
    }

    private var exportButtons: some View {
        HStack(spacing: 12) {
            ShareLink(item: WordTimingsExport(doc: model.doc, name: model.exportBaseName),
                      preview: SharePreview("\(model.exportBaseName).words.json")) {
                Text("逐字時間軸").frame(maxWidth: .infinity)
            }
            .buttonStyle(QuietButtonStyle())
            ShareLink(item: SRTExport(doc: model.doc, name: model.exportBaseName),
                      preview: SharePreview("\(model.exportBaseName).srt")) {
                Text("匯出 SRT")
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }
}

struct BlockCardView: View {
    let model: EditorModel
    let block: Block
    let index: Int
    let timing: ResolvedTiming
    let maybeMisaligned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if maybeMisaligned {
                Text("這段在對齊時，音訊被壓縮，可能時間會跑掉一點點 /ᐠ._. ྀིマ")
                    .font(.footnote).foregroundStyle(Theme.warnText)
            }
            ForEach(Array(block.lines.enumerated()), id: \.element.id) { lineIndex, line in
                if lineIndex > 0 {
                    Button { model.breakBlock(index, atLine: lineIndex) } label: {
                        Label("分成兩段", systemImage: "arrow.turn.down.left")
                            .font(.caption).foregroundStyle(Theme.faint)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .overlay(Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 80), alignment: .center)
                }
                HStack(alignment: .firstTextBaseline) {
                    LineField(line: line, model: model)
                    let over = line.charCount > model.maxChars
                    Text("\(line.charCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(over ? Theme.dangerText : Theme.faint)
                        .accessibilityLabel(over ? "\(line.charCount) 字，超過 \(model.maxChars) 字上限" : "\(line.charCount) 字")
                }
            }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.border, lineWidth: 1))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index + 1)).font(.caption.monospacedDigit()).foregroundStyle(Theme.faint)
            if model.hasAudio {
                Button { model.togglePlay(blockID: block.id, start: timing.start, end: timing.end) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.playingBlockID == block.id ? "stop.fill" : "play.fill")
                        Text(Timing.clock(timing.start)).monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.text)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.playingBlockID == block.id ? "停止播放" : "播放這段字幕")
            } else {
                Text("\(Timing.clock(timing.start)) – \(Timing.clock(timing.end))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            if timing.derived {
                Text("推估").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                    .foregroundStyle(Theme.warnText).background(Theme.warnBG, in: Capsule())
            }
            Spacer()
            Menu {
                if index > 0 {
                    Button("併入上段") { model.mergeUp(index) }
                }
                Button("刪除這段", role: .destructive) { model.deleteBlock(index) }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.muted).frame(width: 32, height: 24)
            }
        }
    }
}
