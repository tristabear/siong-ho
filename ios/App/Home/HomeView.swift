import PhotosUI
import SiongHoCore
import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var photoItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var importing = false
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deleting: Project?
    @State private var showGlossary = false
    @State private var showSettings = false

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = app.error {
                        Notice(kind: .danger, text: Text(error))
                    }
                    if !app.hasAPIKey {
                        APIKeyCard()
                    } else if app.models.state != .ready {
                        ModelCard()
                    } else {
                        pickCard
                    }
                    if !app.projects.isEmpty { projectList }
                }
                .padding(16)
            }
            .background(Theme.canvas)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Text("上好").font(.title2.weight(.semibold))
                        Text("siōng hó").font(.title3).foregroundStyle(Theme.faint)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showGlossary = true } label: { Image(systemName: "character.book.closed") }
                        .accessibilityLabel("我的詞彙")
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("設定")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $app.openProject) { editor in
                EditorView(model: editor)
            }
            .sheet(isPresented: $showGlossary) { GlossaryView() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .fullScreenCover(isPresented: Binding(get: { app.run != nil }, set: { _ in })) {
                ProcessingView()
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .audio]) { result in
                if case .success(let url) = result { importFile(url) }
            }
            .onChange(of: photoItem) { _, item in
                if let item { importPhoto(item) }
            }
            .alert("專案名稱", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("專案名稱", text: $newName)
                Button("取消", role: .cancel) {}
                Button("儲存") { if let p = renaming { app.rename(p, to: newName) } }
            }
            .confirmationDialog(deleting.map { "刪除「\($0.name)」？" } ?? "",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("刪除", role: .destructive) { if let p = deleting { app.delete(p) } }
            }
        }
    }

    private var pickCard: some View {
        Card {
            Text("選一支影片").font(.headline)
            Text("上好會把說話轉成繁體中文字幕，對好每個字的時間，再幫你斷好行。你可以修改後匯出 SRT。")
                .font(.subheadline).foregroundStyle(Theme.muted)
            PhotosPicker(selection: $photoItem, matching: .videos, preferredItemEncoding: .current) {
                Label(importing ? "正在讀取影片…" : "從相簿選影片", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(importing)
            Button { showFiles = true } label: { Label("從檔案選擇", systemImage: "folder") }
                .buttonStyle(QuietButtonStyle())
                .disabled(importing)
        }
    }

    private var projectList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("過去的專案").font(.headline).padding(.top, 8)
            ForEach(app.projects) { project in
                Button { app.open(project) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(project.name).font(.body).foregroundStyle(Theme.text).lineLimit(1)
                        if !project.preview.isEmpty {
                            Text(project.preview).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Text(project.updatedAt.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_TW"))))
                            .font(.caption).foregroundStyle(Theme.faint)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.border, lineWidth: 1))
                }
                .contextMenu {
                    Button("重新命名") { newName = project.name; renaming = project }
                    Button("刪除", role: .destructive) { deleting = project }
                }
            }
            Text("長按專案可以重新命名或刪除。").font(.caption).foregroundStyle(Theme.faint)
        }
    }

    // MARK: import

    private func importPhoto(_ item: PhotosPickerItem) {
        importing = true
        Task {
            defer { importing = false; photoItem = nil }
            do {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { return }
                app.process(video: movie.url, fileName: movie.name)
            } catch {
                app.error = "無法讀取這支影片。"
            }
        }
    }

    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: copy)
            app.process(video: copy, fileName: url.lastPathComponent)
        } catch {
            app.error = "無法讀取這個檔案。"
        }
    }
}

/// A video from the photo library, copied to a temporary file we own.
struct PickedMovie: Transferable {
    let url: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let name = received.file.lastPathComponent
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy, name: name)
        }
    }
}
