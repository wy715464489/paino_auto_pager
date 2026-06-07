import SwiftUI

struct PerformView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ScoreLibrary

    @State private var queue: PerformanceQueue

    @StateObject private var audio = AudioEngineService()
    @State private var currentPageIndex = 0
    @State private var lastAutomaticTurnMeasure: Int?

    init(documents: [ScoreDocument], startDocumentID: UUID) {
        _queue = State(initialValue: PerformanceQueue(documents: documents, startDocumentID: startDocumentID))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            if let document = queue.currentDocument,
               document.sortedPages.indices.contains(currentPageIndex) {
                let page = document.sortedPages[currentPageIndex]
                ScoreImageView(url: library.imageURL(for: page)) { imageSize in
                    PerformanceOverlay(
                        page: page,
                        imageSize: imageSize,
                        currentMeasureIndex: audio.trackingState.currentMeasureIndex,
                        measureProgress: audio.trackingState.measureProgress,
                        showCursor: audio.trackingState.bpm > 0
                    )
                }
                .padding(.bottom, 92)
                .onTapGesture(count: 2) {
                    toggleListening()
                }
                .gesture(
                    DragGesture(minimumDistance: 40)
                        .onEnded { value in
                            if value.translation.width < -40 {
                                nextPage(manual: true)
                            } else if value.translation.width > 40 {
                                previousPage()
                            }
                    }
                )
            } else {
                ContentUnavailableView("没有可演奏的乐谱", systemImage: "music.note")
                    .foregroundStyle(.white)
            }

            controlBar
        }
        .navigationTitle(queue.currentDocument?.title ?? "演奏")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(.black, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") {
                    audio.stop()
                    dismiss()
                }
            }
        }
        .background {
            KeyboardCommandReader {
                previousPage()
            } onRight: {
                nextPage(manual: true)
            }
            .frame(width: 0, height: 0)
        }
        .onAppear {
            if let document = queue.currentDocument {
                audio.configure(document: document, startPageIndex: currentPageIndex)
                audio.start()
            }
        }
        .onReceive(audio.$trackingState) { state in
            handlePageTurn(for: state)
        }
        .alert("麦克风不可用", isPresented: Binding(
            get: { audio.lastError != nil },
            set: { _ in }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(audio.lastError ?? "")
        }
    }

    private var controlBar: some View {
        HStack(spacing: 18) {
            Button {
                previousPage()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(currentPageIndex == 0)

            Button {
                toggleListening()
            } label: {
                Image(systemName: audio.trackingState.isRunning ? "pause.fill" : "mic.fill")
                    .font(.title3)
                    .frame(width: 52, height: 44)
            }
            .buttonStyle(.borderedProminent)

            Button {
                resetToCurrentPage()
            } label: {
                Image(systemName: "location.fill")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Label("乐谱 \(queue.currentIndex + 1)/\(queue.documents.count)", systemImage: "music.note.list")
                    Label("第 \(currentPageIndex + 1)/\(queue.currentDocument?.pages.count ?? 0) 页", systemImage: "doc")
                    Label("第 \(audio.trackingState.currentMeasureIndex + 1) 小节", systemImage: "metronome")
                    ConfidenceBadge(confidence: audio.trackingState.confidence)
                }
                .font(.subheadline)

                HStack(spacing: 14) {
                    Text("BPM \(audio.trackingState.bpm, specifier: "%.0f")")
                    Text("Beat \(audio.trackingState.beatInMeasure + 1, specifier: "%.0f")")
                    Text("模拟光标 \(Int(audio.trackingState.measureProgress * 100))%")
                    Text(audio.trackingState.status)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)

            Spacer()

            Button {
                nextPage(manual: true)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canAdvanceManually)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    private func toggleListening() {
        if audio.trackingState.isRunning {
            audio.stop()
        } else {
            audio.start()
        }
    }

    private func previousPage() {
        guard currentPageIndex > 0 else { return }
        currentPageIndex -= 1
        resetToCurrentPage()
    }

    private func nextPage(manual: Bool) {
        guard let document = queue.currentDocument else { return }
        if currentPageIndex < document.sortedPages.count - 1 {
            currentPageIndex += 1
            if manual {
                resetToCurrentPage()
            }
            return
        }

        if manual {
            advanceToNextScore(continueRunning: false)
        }
    }

    private func resetToCurrentPage() {
        guard queue.currentDocument != nil else { return }
        lastAutomaticTurnMeasure = nil
        audio.reset(toPage: currentPageIndex)
    }

    private func handlePageTurn(for state: TrackingState) {
        guard state.isRunning,
              let document = queue.currentDocument,
              lastAutomaticTurnMeasure != state.currentMeasureIndex
        else {
            return
        }

        if PageTurnController.shouldTurnPage(
                document: document,
                currentPageIndex: currentPageIndex,
                currentMeasureIndex: state.currentMeasureIndex,
                confidence: state.confidence
        ) {
            lastAutomaticTurnMeasure = state.currentMeasureIndex
            nextPage(manual: false)
            return
        }

        if PageTurnController.shouldAdvanceToNextScore(
            document: document,
            currentPageIndex: currentPageIndex,
            currentMeasureIndex: state.currentMeasureIndex,
            confidence: state.confidence
        ) {
            lastAutomaticTurnMeasure = state.currentMeasureIndex
            advanceToNextScore(continueRunning: true)
        }
    }

    private var canAdvanceManually: Bool {
        guard let document = queue.currentDocument else { return false }
        return currentPageIndex < document.sortedPages.count - 1 || queue.hasNextScore
    }

    private func advanceToNextScore(continueRunning: Bool) {
        guard let nextDocument = queue.advanceToNextScore() else { return }
        currentPageIndex = 0
        lastAutomaticTurnMeasure = nil
        audio.switchDocument(document: nextDocument, startPageIndex: currentPageIndex, continueRunning: continueRunning)
    }
}

struct PerformanceOverlay: View {
    let page: ScorePage
    let imageSize: CGSize
    let currentMeasureIndex: Int
    let measureProgress: Double
    let showCursor: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(page.measures) { measure in
                let rect = measure.bounds.denormalized(in: imageSize)
                let isCurrent = measure.index == currentMeasureIndex

                Rectangle()
                    .fill(isCurrent ? Color.green.opacity(0.18) : Color.clear)
                    .overlay {
                        Rectangle()
                            .stroke(isCurrent ? Color.green : Color.clear, lineWidth: 3)
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }

            if showCursor,
               let current = page.measures.first(where: { $0.index == currentMeasureIndex }) {
                let rect = current.bounds.denormalized(in: imageSize)
                let x = rect.minX + rect.width * min(max(measureProgress, 0), 1)

                Rectangle()
                    .fill(Color.blue)
                    .frame(width: 4, height: rect.height)
                    .shadow(color: .blue.opacity(0.5), radius: 4)
                    .position(x: x, y: rect.midY)
                    .overlay(alignment: .top) {
                        Text("模拟")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.blue, in: Capsule())
                            .offset(y: max(rect.minY - rect.midY - 18, -rect.height / 2))
                    }
            }
        }
        .frame(width: imageSize.width, height: imageSize.height)
    }
}
