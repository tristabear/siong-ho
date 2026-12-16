import SiongHoCore
import SwiftUI

/// "我的詞彙", stored on this device instead of behind a login.
struct GlossaryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var right = ""
    @State private var wrong = ""
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case right, wrong }

    private var canAdd: Bool { !right.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("正確寫法") {
                        TextField("例：都發局", text: $right)
                            .focused($focus, equals: .right)
                            .submitLabel(.next)
                            .onSubmit { focus = .wrong }
                    }
                    LabeledContent("常見錯字") {
                        TextField("選填，例：都法局", text: $wrong)
                            .focused($focus, equals: .wrong)
                            .submitLabel(.done)
                            .onSubmit { if canAdd { add() } }
                    }
                    Button { add() } label: {
                        Label("新增詞彙", systemImage: "plus.circle.fill")
                    }
                    .disabled(!canAdd)
                    if let error {
                        Text(error).foregroundStyle(Theme.dangerText).font(.footnote)
                    }
                } header: {
                    Text("新增")
                } footer: {
                    Text("詞彙可協助 OpenAI 寫對專有名詞。若填入常見錯字，逐字稿中的錯字會自動更正。")
                }
                .listRowBackground(Theme.surface)

                Section {
                    if app.glossary.isEmpty {
                        Text("沒有詞彙。可加入人名、地名、機關或品牌名稱。")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    ForEach(app.glossary) { entry in
                        HStack {
                            if entry.isHintOnly {
                                Text(entry.right)
                                Spacer()
                                Text("僅提示").font(.caption).foregroundStyle(Theme.faint)
                            } else {
                                Text(entry.wrong).foregroundStyle(Theme.muted).strikethrough(color: Theme.faint)
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.faint)
                                Text(entry.right)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { app.removeGlossary(app.glossary[i]) }
                    }
                } header: {
                    Text("我的詞彙（\(app.glossary.count)）")
                }
                .listRowBackground(Theme.surface)
            }
            .tint(Theme.accent)
            .themedList()
            .navigationTitle("我的詞彙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.fontWeight(.semibold) }
                if !app.glossary.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
            }
        }
    }

    private func add() {
        do {
            try app.addGlossary(wrong: wrong, right: right)
            wrong = ""
            right = ""
            error = nil
            focus = .right
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "無法新增詞彙。"
        }
    }
}
