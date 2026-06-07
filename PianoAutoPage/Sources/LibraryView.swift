import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: ScoreLibrary
    @State private var showingImport = false

    var body: some View {
        NavigationStack {
            Group {
                if library.documents.isEmpty {
                    ContentUnavailableView(
                        "还没有乐谱",
                        systemImage: "music.note.list",
                        description: Text("从相册导入乐谱图片，标好小节后即可试验自动翻页。")
                    )
                } else {
                    List {
                        ForEach(library.documents) { document in
                            NavigationLink(value: document.id) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(document.title)
                                        .font(.headline)
                                    HStack(spacing: 12) {
                                        Label("\(document.pages.count) 页", systemImage: "doc.on.doc")
                                        Label("\(document.totalMeasureCount) 小节", systemImage: "metronome")
                                        Text(document.updatedAt, style: .date)
                                    }
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 6)
                            }
                        }
                        .onDelete { offsets in
                            let documentsToDelete = offsets.compactMap { index in
                                library.documents.indices.contains(index) ? library.documents[index] : nil
                            }
                            for document in documentsToDelete {
                                library.delete(document)
                            }
                        }
                        .onMove(perform: library.moveDocuments)
                    }
                }
            }
            .navigationTitle("PianoAutoPage")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingImport = true
                    } label: {
                        Label("导入", systemImage: "plus")
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let document = library.documents.first(where: { $0.id == id }) {
                    ScoreSetupView(document: document)
                } else {
                    ContentUnavailableView("乐谱不存在", systemImage: "exclamationmark.triangle")
                }
            }
            .sheet(isPresented: $showingImport) {
                ImportScoreView()
                    .environmentObject(library)
            }
            .alert("存储错误", isPresented: Binding(
                get: { library.lastError != nil },
                set: { if !$0 { library.lastError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(library.lastError ?? "")
            }
        }
    }
}
