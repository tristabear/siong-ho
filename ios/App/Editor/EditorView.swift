import SiongHoCore
import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showHelp = false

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

                ShareLink(item: SRTExport(doc: model.doc, name: model.exportBaseName),
                          preview: SharePreview("\(model.exportBaseName).srt")) {
                    Label("匯出 SRT", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.canvas)
        .navigationTitle(model.project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showHelp = true } label: { Image(systemName: "questionmark.circle") }
                    .accessibilityLabel("編輯說明")
                Menu {
                    ShareLink(item: SRTExport(doc: model.doc, name: model.exportBaseName),
                              preview: SharePreview("\(model.exportBaseName).srt")) {
                        Label("SRT 字幕檔", systemImage: "captions.bubble")
                    }
                    ShareLink(item: WordTimingsExport(doc: model.doc, name: model.exportBaseName),
                              preview: SharePreview("\(model.exportBaseName).words.json")) {
                        Label("逐字時間軸（JSON）", systemImage: "text.word.spacing")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("匯出")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .fontWeight(.semibold)
            }
        }
        .sheet(isPresented: $showHelp) { EditorHelp() }
        .onDisappear {
            model.stop()
            model.saveNow()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.saveNow() }
        }
    }

    private var settings: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("每行最多 \(model.maxChars) 字").font(.subheadline.weight(.semibold))
                Text("\(model.doc.count) 段字幕" + (model.overLimitCount > 0 ? "・\(model.overLimitCount) 行超過" : ""))
                    .font(.caption).foregroundStyle(model.overLimitCount > 0 ? Theme.dangerText : Theme.muted)
            }
            Spacer()
            Stepper("每行最多字數", value: $model.maxChars, in: 1...40)
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// How editing works, from the toolbar's help button.
private struct EditorHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                tip("return", "換行", "在一行中間按 **換行**，會在同一段裡換成兩行。")
                tip("arrow.turn.down.left", "分成兩段", "兩行之間的 **分成兩段**，可以把一段字幕拆成兩段。")
                tip("delete.left", "併回上一行", "在一行開頭按 **刪除鍵**，會併回上一行。")
                tip("play.fill", "聽這一段", "按時間旁的播放鍵，聽這段字幕的聲音。")
                tip("clock", "時間不會重算", "這些修改都沿用原本的時間軸。新打的字沒有時間，會用虛線標出，匯出時由前後的字推估。")
            }
            .navigationTitle("怎麼編輯")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("好") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func tip(_ icon: String, _ title: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconTile(systemName: icon, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 2)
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
                Label("這段在對齊時，音訊被壓縮，可能時間會跑掉一點點 /ᐠ._. ྀིマ", systemImage: "exclamationmark.triangle.fill")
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
                    .background(alignment: .center) {
                        HStack { Rectangle().frame(height: 0.5); Spacer().frame(width: 96); Rectangle().frame(height: 0.5) }
                            .foregroundStyle(Theme.faint.opacity(0.6))
                    }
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
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            if maybeMisaligned {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.warnText.opacity(0.5), lineWidth: 1)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index + 1))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.muted)
            if model.hasAudio {
                let playing = model.playingBlockID == block.id
                Button { model.togglePlay(blockID: block.id, start: timing.start, end: timing.end) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: playing ? "stop.fill" : "play.fill").font(.caption2)
                        Text(Timing.clock(timing.start)).monospacedDigit()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(playing ? Theme.onBrand : Theme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(playing ? Theme.brand : Theme.sunken, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? "停止播放" : "播放這段字幕")
            } else {
                Text("\(Timing.clock(timing.start)) – \(Timing.clock(timing.end))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            if timing.derived {
                Text("推估").font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3)
                    .foregroundStyle(Theme.warnText).background(Theme.warnBG, in: Capsule())
            }
            Spacer()
            Menu {
                if index > 0 {
                    Button { model.mergeUp(index) } label: { Label("併入上段", systemImage: "arrow.up.to.line") }
                }
                Button(role: .destructive) { model.deleteBlock(index) } label: { Label("刪除這段", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 36, height: 28).contentShape(Rectangle())
            }
        }
    }
}
