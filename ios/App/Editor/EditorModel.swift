import AVFoundation
import Foundation
import SiongHoCore
import SwiftUI

/// One open project. Every edit goes through SiongHoCore's CaptionEditing,
/// which only regroups tokens - timestamps are never recomputed
/// (DECISIONS.md #3). Changes are saved to this device a moment after the
/// last edit.
@MainActor
@Observable
final class EditorModel: Hashable {
    private(set) var project: Project
    var doc: CaptionDoc { didSet { scheduleSave() } }
    var maxChars: Int { didSet { scheduleSave() } }

    /// Where the caret goes after a structural edit (split/merge).
    var pendingCaret: Caret?
    private(set) var playingBlockID: UUID?
    private(set) var saving = false

    private let store: ProjectStore
    private let onSave: (Project) -> Void
    private var saveTask: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var stopTimer: Timer?

    init(project: Project, store: ProjectStore, onSave: @escaping (Project) -> Void) {
        self.project = project
        self.doc = project.doc
        self.maxChars = project.maxCharsPerLine
        self.store = store
        self.onSave = onSave
        if let url = store.audioURL(for: project.id) {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
        }
    }

    static func == (a: EditorModel, b: EditorModel) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    var hasAudio: Bool { player != nil }

    // MARK: derived

    var timings: [ResolvedTiming] { Timing.resolve(doc) }

    var issues: [TimingIssue] { Timing.issues(doc, timings) }

    var overLimitCount: Int {
        doc.reduce(0) { $0 + $1.lines.filter { $0.charCount > maxChars }.count }
    }

    // MARK: edits

    func changeText(lineID: UUID, to text: String) {
        doc = CaptionEditing.editText(doc, lineID: lineID, text: text)
    }

    func split(lineID: UUID, at tokenIndex: Int) {
        apply(CaptionEditing.splitLine(doc, lineID: lineID, at: tokenIndex))
    }

    func mergeBackwards(lineID: UUID) {
        apply(CaptionEditing.mergeLineBackwards(doc, lineID: lineID))
    }

    func pasteMultiline(lineID: UUID, text: String) {
        apply(CaptionEditing.explodeNewlines(doc, lineID: lineID, text: text))
    }

    func breakBlock(_ blockIndex: Int, atLine lineIndex: Int) {
        doc = CaptionEditing.breakBlock(doc, blockIndex: blockIndex, lineIndex: lineIndex)
    }

    func mergeUp(_ blockIndex: Int) {
        doc = CaptionEditing.mergeBlockUp(doc, blockIndex: blockIndex)
    }

    func deleteBlock(_ blockIndex: Int) {
        doc = CaptionEditing.deleteBlock(doc, blockIndex: blockIndex)
    }

    private func apply(_ result: EditResult) {
        doc = result.doc
        pendingCaret = result.caret
    }

    // MARK: saving

    private func scheduleSave() {
        saveTask?.cancel()
        saving = true
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        project.doc = doc
        project.maxCharsPerLine = maxChars
        project.updatedAt = Date()
        try? store.save(project)
        saving = false
        onSave(project)
    }

    // MARK: playback

    func togglePlay(blockID: UUID, start: Double, end: Double) {
        guard let player else { return }
        if playingBlockID == blockID && player.isPlaying {
            stop()
            return
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.currentTime = start
        player.play()
        playingBlockID = blockID
        stopTimer?.invalidate()
        stopTimer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
            guard let self, let p = self.player else { return }
            if !p.isPlaying || p.currentTime >= end { self.stop() }
        }
    }

    func stop() {
        player?.pause()
        stopTimer?.invalidate()
        stopTimer = nil
        playingBlockID = nil
    }

    // MARK: export

    var exportBaseName: String {
        let name = project.fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "captions" : name
    }
}

/// The SRT, written to a temporary file only when shared.
struct SRTExport: Transferable {
    let doc: CaptionDoc
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .srt) { export in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(export.name).srt")
            try Timing.srtData(export.doc).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// The per-character timing sidecar.
struct WordTimingsExport: Transferable {
    let doc: CaptionDoc
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { export in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(export.name).words.json")
            try Timing.wordTimingsJSON(export.doc).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

import UniformTypeIdentifiers

extension UTType {
    /// SubRip subtitles. Declared by extension so it works whether or not
    /// the system knows the type.
    static let srt = UTType(filenameExtension: "srt", conformingTo: .plainText) ?? .plainText
}
