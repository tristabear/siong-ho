import SiongHoCore
import SwiftUI

/// The stage list the web app's UploadPanel showed, with a ticking
/// elapsed time as the honest sign a long stage is still alive.
struct ProcessingView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmCancel = false

    private let steps: [PipelineStage] = [.audio, .transcribe, .align, .glossary, .chunk]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let run = app.run {
                VStack(alignment: .leading, spacing: 4) {
                    Text("正在做字幕").font(.title2.weight(.semibold))
                    Text(run.fileName).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                }

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(steps, id: \.self) { step in
                        row(step, current: run.stage, fraction: run.fraction)
                    }
                }

                TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
                    let s = Int(context.date.timeIntervalSince(run.startedAt))
                    Text("已經過 \(s / 60) 分 \(s % 60) 秒").font(.footnote.monospacedDigit()).foregroundStyle(Theme.faint)
                }

                Text("處理時請讓 app 保持在畫面上。切到別的 app 可能會讓處理中斷。")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("取消") { confirmCancel = true }
                .buttonStyle(QuietButtonStyle())
                .frame(maxWidth: .infinity)
        }
        .padding(24)
        .background(Theme.canvas)
        .confirmationDialog("要取消這次處理嗎？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("取消處理", role: .destructive) { app.cancelRun() }
            Button("繼續處理", role: .cancel) {}
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private func row(_ step: PipelineStage, current: PipelineStage, fraction: Double?) -> some View {
        let order = steps.firstIndex(of: step)!
        let currentOrder = steps.firstIndex(of: current) ?? steps.count
        HStack(spacing: 12) {
            Group {
                if order < currentOrder {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.text)
                } else if order == currentOrder {
                    ProgressView()
                } else {
                    Image(systemName: "circle").foregroundStyle(Theme.faint)
                }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(step.title)
                        .foregroundStyle(order <= currentOrder ? Theme.text : Theme.faint)
                    if step == .align && order == currentOrder {
                        Text("・這一步最久").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                if order == currentOrder, let fraction {
                    ProgressView(value: fraction).frame(maxWidth: 200)
                }
            }
        }
    }
}
