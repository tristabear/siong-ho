import SiongHoCore
import SwiftUI

/// The run in progress: overall progress, each stage, and a ticking
/// elapsed time as the honest sign a long stage is still alive.
struct ProcessingView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmCancel = false

    private let steps: [PipelineStage] = [.audio, .transcribe, .align, .glossary, .chunk]

    var body: some View {
        // A navigation bar keeps the content clear of the Dynamic Island and
        // holds 取消 where full-screen tasks put it, so it can never be
        // pushed off the bottom of the screen.
        NavigationStack {
            Group {
            if let run = app.run {
                let current = steps.firstIndex(of: run.stage) ?? steps.count
                // Centred when it fits; scrolls on a screen too short for it.
                ScrollView {
                    VStack(spacing: 28) {
                        VStack(spacing: 14) {
                            ZStack {
                                Circle().stroke(Theme.sunken, lineWidth: 8)
                                Circle()
                                    .trim(from: 0, to: overall(current: current, fraction: run.fraction))
                                    .stroke(Theme.brand, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .animation(.easeInOut(duration: 0.4), value: run.fraction)
                                    .animation(.easeInOut(duration: 0.4), value: current)
                                Image(systemName: "waveform")
                                    .font(.system(size: 34, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .symbolEffect(.variableColor.iterative, options: .repeating)
                            }
                            .frame(width: 112, height: 112)

                            Text("正在新增字幕").font(.title2.weight(.bold))
                            Text(run.fileName).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                            TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
                                let s = Int(context.date.timeIntervalSince(run.startedAt))
                                Text("已經過 \(s / 60) 分 \(s % 60) 秒")
                                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.faint)
                            }
                        }

                        Card(spacing: 0) {
                            ForEach(Array(steps.enumerated()), id: \.element) { order, step in
                                if order > 0 { Divider().padding(.leading, 40) }
                                row(step, order: order, current: current, fraction: run.fraction)
                            }
                        }

                        Label("處理完成前，請不要關閉 App 或切換到其他 App。", systemImage: "iphone")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.center, for: .alignment)
                .scrollBounceBehavior(.basedOnSize)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { confirmCancel = true }
                }
            }
        }
        .confirmationDialog("要取消處理嗎？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("取消處理", role: .destructive) { app.cancelRun() }
            Button("繼續處理", role: .cancel) {}
        }
        .interactiveDismissDisabled()
    }

    /// Rough overall progress. On an iPhone, waiting for OpenAI's
    /// transcription is the longest stage; alignment takes seconds.
    private func overall(current: Int, fraction: Double?) -> Double {
        let weights: [Double] = [0.1, 0.55, 0.25, 0.02, 0.08]
        let done = weights.prefix(current).reduce(0, +)
        guard current < weights.count else { return 1 }
        return min(1, done + weights[current] * (fraction ?? 0.3))
    }

    @ViewBuilder
    private func row(_ step: PipelineStage, order: Int, current: Int, fraction: Double?) -> some View {
        HStack(spacing: 14) {
            Group {
                if order < current {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                } else if order == current {
                    ProgressView()
                } else {
                    Image(systemName: "circle").foregroundStyle(Theme.faint)
                }
            }
            .font(.title3)
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 6) {
                Text(step.title)
                    .font(.body.weight(order == current ? .semibold : .regular))
                    .foregroundStyle(order <= current ? Theme.text : Theme.faint)
                if order == current, let fraction {
                    ProgressView(value: fraction).tint(Theme.accent)
                }
            }
        }
        .padding(.vertical, 12)
    }
}
