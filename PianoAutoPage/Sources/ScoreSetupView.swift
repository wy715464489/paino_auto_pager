import SwiftUI

struct ScoreSetupView: View {
    @EnvironmentObject private var library: ScoreLibrary

    @State private var draft: ScoreDocument
    @State private var selectedPageIndex = 0
    @State private var showingPerform = false
    @State private var saveMessage: String?

    init(document: ScoreDocument) {
        _draft = State(initialValue: document.normalizedForStorage())
    }

    var body: some View {
        VStack(spacing: 0) {
            setupToolbar
            Divider()

            if draft.sortedPages.indices.contains(selectedPageIndex) {
                let page = draft.sortedPages[selectedPageIndex]
                ScoreImageView(url: library.imageURL(for: page)) { imageSize in
                    MeasureEditOverlay(
                        page: bindingForPage(page.id),
                        imageSize: imageSize
                    )
                }
                .background(Color(uiColor: .secondarySystemBackground))
            } else {
                ContentUnavailableView("没有页面", systemImage: "doc")
            }
        }
        .navigationTitle(draft.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    save()
                } label: {
                    Label("保存", systemImage: "square.and.arrow.down")
                }

                Button {
                    save()
                    showingPerform = true
                } label: {
                    Label("演奏", systemImage: "play.fill")
                }
                .disabled(draft.totalMeasureCount == 0)
            }
        }
        .sheet(isPresented: $showingPerform) {
            NavigationStack {
                PerformView(
                    documents: performanceDocuments(),
                    startDocumentID: draft.id
                )
                    .environmentObject(library)
            }
        }
        .alert("保存失败", isPresented: Binding(
            get: { saveMessage != nil },
            set: { if !$0 { saveMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(saveMessage ?? "")
        }
    }

    private var setupToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                Picker("页面", selection: $selectedPageIndex) {
                    ForEach(Array(draft.sortedPages.enumerated()), id: \.element.id) { index, _ in
                        Text("第 \(index + 1) 页").tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .frame(minWidth: 220, maxWidth: 420)

                Divider()

                Button {
                    applyGridMeasures(rowCount: currentPageRowCount, measuresPerRow: 4)
                } label: {
                    Label("每行 4", systemImage: "square.grid.2x2")
                }

                Button {
                    applyGridMeasures(rowCount: currentPageRowCount, measuresPerRow: 8)
                } label: {
                    Label("每行 8", systemImage: "square.grid.3x3")
                }

                Stepper("谱表行 \(currentPageRowCount)", value: Binding(
                    get: { currentPageRowCount },
                    set: { applyGridMeasures(rowCount: $0, measuresPerRow: currentPageMeasuresPerRow) }
                ), in: 1...8)
                .frame(width: 150)

                Stepper("每行 \(currentPageMeasuresPerRow)", value: Binding(
                    get: { currentPageMeasuresPerRow },
                    set: { applyGridMeasures(rowCount: currentPageRowCount, measuresPerRow: $0) }
                ), in: 1...12)
                .frame(width: 150)

                Picker("拍号", selection: $draft.defaultTimeSignature) {
                    ForEach(TimeSignature.common) { signature in
                        Text(signature.displayName).tag(signature)
                    }
                }
                .frame(width: 130)
            }
            .padding(12)
        }
    }

    private var currentPageMeasureCount: Int {
        guard draft.sortedPages.indices.contains(selectedPageIndex) else { return 0 }
        return draft.sortedPages[selectedPageIndex].measures.count
    }

    private var currentPageRowCount: Int {
        guard draft.sortedPages.indices.contains(selectedPageIndex) else { return 4 }
        return max(1, ScoreSetupView.rowGroups(for: draft.sortedPages[selectedPageIndex].measures).count)
    }

    private var currentPageMeasuresPerRow: Int {
        guard draft.sortedPages.indices.contains(selectedPageIndex) else { return 4 }
        let groups = ScoreSetupView.rowGroups(for: draft.sortedPages[selectedPageIndex].measures)
        return max(1, groups.map(\.count).max() ?? currentPageMeasureCount)
    }

    private func bindingForPage(_ pageID: UUID) -> Binding<ScorePage> {
        Binding {
            draft.pages.first(where: { $0.id == pageID }) ?? ScorePage(imageFileName: "", order: 0)
        } set: { updatedPage in
            guard let index = draft.pages.firstIndex(where: { $0.id == pageID }) else { return }
            draft.pages[index] = updatedPage
            draft = draft.normalizedForStorage()
        }
    }

    private func applyEqualMeasures(_ count: Int) {
        guard draft.sortedPages.indices.contains(selectedPageIndex) else { return }
        let pageID = draft.sortedPages[selectedPageIndex].id
        guard let index = draft.pages.firstIndex(where: { $0.id == pageID }) else { return }
        draft.pages[index].measures = ScoreLibrary.equalMeasures(count: count)
        draft = draft.normalizedForStorage()
    }

    private func applyGridMeasures(rowCount: Int, measuresPerRow: Int) {
        guard draft.sortedPages.indices.contains(selectedPageIndex) else { return }
        let pageID = draft.sortedPages[selectedPageIndex].id
        guard let index = draft.pages.firstIndex(where: { $0.id == pageID }) else { return }
        draft.pages[index].measures = ScoreLibrary.gridMeasures(rowCount: rowCount, measuresPerRow: measuresPerRow)
        draft = draft.normalizedForStorage()
    }

    private static func rowGroups(for measures: [MeasureRegion]) -> [[MeasureRegion]] {
        let sortedMeasures = measures.sorted { left, right in
            if abs(left.bounds.y - right.bounds.y) > 0.04 {
                return left.bounds.y < right.bounds.y
            }
            return left.bounds.minX < right.bounds.minX
        }

        return sortedMeasures.reduce(into: [[MeasureRegion]]()) { groups, measure in
            if let last = groups.indices.last,
               let rowY = groups[last].first?.bounds.y,
               abs(rowY - measure.bounds.y) <= 0.04 {
                groups[last].append(measure)
            } else {
                groups.append([measure])
            }
        }
    }

    private func save() {
        do {
            draft = draft.normalizedForStorage()
            try library.update(draft)
        } catch {
            saveMessage = error.localizedDescription
        }
    }

    private func performanceDocuments() -> [ScoreDocument] {
        let normalizedDraft = draft.normalizedForStorage()
        var documents = library.documents
        if let index = documents.firstIndex(where: { $0.id == normalizedDraft.id }) {
            documents[index] = normalizedDraft
        } else {
            documents.insert(normalizedDraft, at: 0)
        }
        return documents
    }
}

struct MeasureEditOverlay: View {
    @Binding var page: ScorePage
    let imageSize: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(page.measures) { measure in
                let rect = measure.bounds.denormalized(in: imageSize)
                Rectangle()
                    .fill(Color.yellow.opacity(0.12))
                    .overlay(alignment: .topLeading) {
                        Text("\(measure.index + 1)")
                            .font(.caption2.monospacedDigit())
                            .padding(4)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    }
                    .overlay {
                        Rectangle()
                            .stroke(Color.yellow.opacity(0.65), lineWidth: 1)
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }

            ForEach(boundaryIndices, id: \.self) { index in
                BoundaryHandle(page: $page, boundaryIndex: index, imageSize: imageSize)
            }
        }
        .frame(width: imageSize.width, height: imageSize.height)
    }

    private var boundaryIndices: [Int] {
        guard page.measures.count > 1 else { return [] }
        return (0..<(page.measures.count - 1)).filter { index in
            let left = page.measures[index].bounds
            let right = page.measures[index + 1].bounds
            return abs(left.y - right.y) <= 0.04
        }
    }
}

struct BoundaryHandle: View {
    @Binding var page: ScorePage
    let boundaryIndex: Int
    let imageSize: CGSize

    var body: some View {
        let boundaryX = currentBoundaryX()
        let rowRect = currentRowRect()
        Rectangle()
            .fill(Color.blue)
            .frame(width: 6, height: max(rowRect.height * imageSize.height, 20))
            .position(
                x: boundaryX * imageSize.width,
                y: (rowRect.y + rowRect.height / 2) * imageSize.height
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        updateBoundary(to: value.location.x / max(imageSize.width, 1))
                    }
            )
            .accessibilityLabel("小节线 \(boundaryIndex + 1)")
    }

    private func currentBoundaryX() -> Double {
        guard page.measures.indices.contains(boundaryIndex) else { return 0 }
        return page.measures[boundaryIndex].bounds.maxX
    }

    private func currentRowRect() -> NormalizedRect {
        guard page.measures.indices.contains(boundaryIndex) else {
            return NormalizedRect(x: 0, y: 0, width: 1, height: 1)
        }
        return page.measures[boundaryIndex].bounds
    }

    private func updateBoundary(to proposedX: Double) {
        guard page.measures.indices.contains(boundaryIndex),
              page.measures.indices.contains(boundaryIndex + 1)
        else {
            return
        }

        let left = page.measures[boundaryIndex].bounds
        let right = page.measures[boundaryIndex + 1].bounds
        let lowerBound = left.minX + 0.03
        let upperBound = right.maxX - 0.03
        let x = min(max(proposedX, lowerBound), upperBound)

        page.measures[boundaryIndex].bounds = NormalizedRect(
            x: left.minX,
            y: left.y,
            width: x - left.minX,
            height: left.height
        )

        page.measures[boundaryIndex + 1].bounds = NormalizedRect(
            x: x,
            y: right.y,
            width: right.maxX - x,
            height: right.height
        )
    }
}
