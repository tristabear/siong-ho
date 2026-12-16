import SiongHoCore
import SwiftUI

/// "我的詞彙", now stored on this device instead of behind a login.
struct GlossaryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var right = ""
    @State private var wrong = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("正確字詞，例：都發局", text: $right)
                    TextField("常見錯誤打法（選填）", text: $wrong)
                    Button("新增") { add() }
                        .disabled(right.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let error {
                        Text(error).foregroundStyle(Theme.dangerText).font(.footnote)
                    }
                } footer: {
                    Text("新增的詞彙會幫助轉文字時寫對，也會在逐字稿中自動修正。如果知道常被打錯成什麼，可以填在第二格。")
                }

                Section("我的詞彙") {
                    if app.glossary.isEmpty {
                        Text("還沒有新增任何詞彙。").foregroundStyle(Theme.muted)
                    }
                    ForEach(app.glossary) { entry in
                        if entry.isHintOnly {
                            Text("\(entry.right) ") + Text("（僅提示，無自動替換）").foregroundStyle(Theme.faint).font(.footnote)
                        } else {
                            Text("\(entry.wrong) → \(entry.right)")
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { app.removeGlossary(app.glossary[i]) }
                    }
                }
            }
            .navigationTitle("我的詞彙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func add() {
        do {
            try app.addGlossary(wrong: wrong, right: right)
            wrong = ""
            right = ""
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "新增失敗。"
        }
    }
}
