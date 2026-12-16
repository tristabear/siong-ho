import PhotosUI
import SiongHoCore
import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var importing = false
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deleting: Project?
    @State private var showGlossary = false
    @State private var showSettings = false
    @State private var query = ""

    private var canCreate: Bool { app.hasAPIKey && app.models.state == .ready && !importing }

    private var visibleProjects: [Project] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return app.projects }
        return app.projects.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.preview.contains(q) }
    }

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            List {
                Section {
                    HomeHero()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
                .listRowBackground(Theme.surface)
                if let error = app.error {
                    Section {
                        Notice(kind: .danger, text: Text(error))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .onTapGesture { withAnimation { app.error = nil } }
                    }
                    .listRowBackground(Theme.surface)
                }
                if app.hasAPIKey && app.models.state != .ready {
                    Section { ModelCard() }
                    .listRowBackground(Theme.surface)
                }
                if app.projects.isEmpty {
                    GuideSections()
                } else {
                    Section {
                        ForEach(visibleProjects) { project in
                            projectRow(project)
                        }
                    } header: {
                        Text("專案")
                    }
                    .listRowBackground(Theme.surface)
                    Section {
                        NavigationLink { GuideView() } label: {
                            Label("使用說明", systemImage: "book")
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .listStyle(.insetGrouped)
            .themedList()
            .listSectionSpacing(.compact)
            .navigationTitle("上好")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .modifier(SearchWhenMany(enabled: app.projects.count > 5, query: $query))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showGlossary = true } label: { Image(systemName: "character.book.closed") }
                        .accessibilityLabel("我的詞彙")
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("設定")
                }
            }
            .safeAreaInset(edge: .bottom) { newButton }
            .navigationDestination(item: $app.openProject) { editor in
                EditorView(model: editor)
            }
            .sheet(isPresented: $showGlossary) { GlossaryView() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .fullScreenCover(isPresented: Binding(get: { app.run != nil }, set: { _ in })) {
                ProcessingView()
            }
            .fullScreenCover(isPresented: Binding(get: { !app.hasAPIKey }, set: { _ in })) {
                OnboardingView()
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .videos,
                          preferredItemEncoding: .current)
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .audio]) { result in
                if case .success(let url) = result { importFile(url) }
            }
            .onChange(of: photoItem) { _, item in
                if let item { importPhoto(item) }
            }
            .alert("重新命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("專案名稱", text: $newName)
                Button("取消", role: .cancel) {}
                Button("儲存") { if let p = renaming { app.rename(p, to: newName) } }
            }
            .confirmationDialog(deleting.map { "刪除「\($0.name)」？" } ?? "",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("刪除專案", role: .destructive) { if let p = deleting { withAnimation { app.delete(p) } } }
            } message: {
                Text("此專案的字幕與音訊將從這部 iPhone 刪除，且無法復原。")
            }
        }
    }

    // MARK: rows

    private func projectRow(_ project: Project) -> some View {
        Button { app.open(project) } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    if !project.preview.isEmpty {
                        Text(project.preview).font(.subheadline).foregroundStyle(Theme.text.opacity(0.8)).lineLimit(1)
                    }
                    Text(subtitle(for: project)).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { deleting = project } label: { Label("刪除", systemImage: "trash") }
            Button { newName = project.name; renaming = project } label: { Label("重新命名", systemImage: "pencil") }
                .tint(.gray)
        }
        .contextMenu {
            Button { newName = project.name; renaming = project } label: { Label("重新命名", systemImage: "pencil") }
            Button(role: .destructive) { deleting = project } label: { Label("刪除", systemImage: "trash") }
        }
    }

    private func subtitle(for project: Project) -> String {
        let date = project.updatedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh_TW")))
        return "\(date)・\(project.doc.count) 段字幕"
    }

    private var newButton: some View {
        Menu {
            Button { showPhotos = true } label: { Label("從照片選擇", systemImage: "photo.on.rectangle") }
            Button { showFiles = true } label: { Label("從檔案選擇", systemImage: "folder") }
        } label: {
            HStack(spacing: 8) {
                if importing {
                    ProgressView().tint(Theme.onBrand)
                    Text("正在讀取影片…")
                } else {
                    Image(systemName: "plus")
                    Text("新增字幕")
                }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(canCreate || importing ? Theme.onBrand : Theme.faint)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            // Solid even when disabled, so the list never shows through.
            .background(canCreate || importing ? Theme.brand : Theme.sunken,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(!canCreate)
        .tint(Theme.accent)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(alignment: .bottom) {
            LinearGradient(colors: [Theme.canvas.opacity(0), Theme.canvas], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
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
                app.error = "無法讀取這部影片。"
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
            app.error = "無法讀取此檔案。"
        }
    }
}

/// Search only earns its place once the project list is long.
private struct SearchWhenMany: ViewModifier {
    let enabled: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $query, prompt: "搜尋")
        } else {
            content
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
