import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: ScoreLibrary
    @State private var showingImport = false
    @State private var preparingDocumentID: UUID?
    @State private var performingDocumentID: UUID?
    @State private var setupDocument: ScoreDocument?

    var body: some View {
        NavigationStack {
            Group {
                if library.documents.isEmpty {
                    ContentUnavailableView(
                        "还没有乐谱",
                        systemImage: "music.note.list",
                        description: Text("从相册导入乐谱图片，点击乐谱后会自动分节并开始监听。")
                    )
                } else {
                    List {
                        ForEach(library.documents) { document in
                            HStack(spacing: 12) {
                                Button {
                                    startPerformance(for: document.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(document.title)
                                            .font(.headline)
                                        HStack(spacing: 12) {
                                            Label("\(document.pages.count) 页", systemImage: "doc.on.doc")
                                            Label("\(document.totalMeasureCount) 小节", systemImage: "metronome")
                                            Text(document.updatedAt, style: .date)
                                            if preparingDocumentID == document.id {
                                                Label("自动分节中", systemImage: "waveform.path.ecg")
                                            }
                                        }
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .padding(.vertical, 6)
                                }
                                .buttonStyle(.plain)
                                .disabled(preparingDocumentID != nil)

                                Button {
                                    setupDocument = document
                                } label: {
                                    Image(systemName: "slider.horizontal.3")
                                        .frame(width: 40, height: 40)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("设置乐谱")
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
            .sheet(item: $setupDocument) { document in
                NavigationStack {
                    ScoreSetupView(document: document)
                        .environmentObject(library)
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { performingDocumentID != nil },
                set: { if !$0 { performingDocumentID = nil } }
            )) {
                if let performingDocumentID {
                    NavigationStack {
                        PerformView(
                            documents: library.documents,
                            startDocumentID: performingDocumentID
                        )
                        .environmentObject(library)
                    }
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

    private func startPerformance(for documentID: UUID) {
        preparingDocumentID = documentID
        do {
            let prepared = try library.autoPrepareForPerformance(documentID: documentID)
            preparingDocumentID = nil
            performingDocumentID = prepared.id
        } catch {
            preparingDocumentID = nil
            library.lastError = error.localizedDescription
        }
    }
}
