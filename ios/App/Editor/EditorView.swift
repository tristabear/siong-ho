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
                    Notice(text: Text("\(untimed) 段字幕在編輯後失去原始時間軸，匯出時會依前後字幕推估，並標示為「推估」。"))
                }
                if !misaligned.isEmpty {
                    Notice(text: Text("\(misaligned.count) 段字幕的時間可能被壓縮，建議對照影片確認。"))
                }

                ForEach(Array(model.doc.enumerated()), id: \.element.id) { index, block in
                    if index > 0 {
                        // Sits in the gap between two captions and joins them.
                        Button {
                            withAnimation(.snappy) { model.mergeUp(index) }
                        } label: {
                            Label("合併", systemImage: "rectangle.compress.vertical")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Theme.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.text.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, -4)
                        .accessibilityLabel("與上一段合併")
                    }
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
                    .accessibilityLabel("編輯方式")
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
                Text("\(model.doc.count) 段字幕" + (model.overLimitCount > 0 ? "・\(model.overLimitCount) 行超過上限" : ""))
                    .font(.caption).foregroundStyle(model.overLimitCount > 0 ? Theme.dangerText : Theme.muted)
            }
            Spacer()
            Stepper("每行最多字數", value: $model.maxChars, in: 1...40)
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// How editing works, from the toolbar's help button.
private struct EditorHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                tip("return", "換行", "在行中按「換行」，將此段分成兩行。")
                tip("arrow.turn.down.left", "分成兩段", "點選兩行之間的「分成兩段」，將一段字幕拆成兩段。")
                tip("delete.left", "合併至上一行", "在行首按「刪除鍵」，與上一行合併。")
                tip("rectangle.compress.vertical", "與上一段合併", "點選兩段字幕之間的「合併」，將兩段合為一段。")
                tip("play.fill", "播放此段", "點選時間旁的播放按鈕，播放此段音訊。")
                tip("clock", "時間軸不會重新計算", "以上編輯都沿用原本的時間軸。新輸入的文字沒有時間，以虛線標示，匯出時依前後文字推估。")
            }
            .themedList()
            .navigationTitle("編輯方式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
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
                Label("此段時間可能被壓縮，請對照影片確認。", systemImage: "exclamationmark.triangle.fill")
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
            // An outline like 有影's cards, so each caption reads as its
            // own card on the dark background; amber when its timing may
            // be off.
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(maybeMisaligned ? Theme.warnText.opacity(0.6) : Theme.border, lineWidth: 1)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index + 1))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.accent)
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
                .accessibilityLabel(playing ? "停止播放" : "播放此段")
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
                Button(role: .destructive) { model.deleteBlock(index) } label: { Label("刪除此段", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 36, height: 28).contentShape(Rectangle())
            }
        }
    }
}
