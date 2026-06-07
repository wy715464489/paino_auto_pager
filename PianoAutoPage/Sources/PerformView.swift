import SwiftUI

struct PerformView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ScoreLibrary

    let document: ScoreDocument

    @StateObject private var audio = AudioEngineService()
    @State private var currentPageIndex = 0
    @State private var lastAutomaticTurnMeasure: Int?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            if document.sortedPages.indices.contains(currentPageIndex) {
                let page = document.sortedPages[currentPageIndex]
                ScoreImageView(url: library.imageURL(for: page)) { imageSize in
                    PerformanceOverlay(
                        page: page,
                        imageSize: imageSize,
                        currentMeasureIndex: audio.trackingState.currentMeasureIndex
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
            }

            controlBar
        }
        .navigationTitle(document.title)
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
            audio.configure(document: document, startPageIndex: currentPageIndex)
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
                    Label("第 \(currentPageIndex + 1)/\(document.pages.count) 页", systemImage: "doc")
                    Label("第 \(audio.trackingState.currentMeasureIndex + 1) 小节", systemImage: "metronome")
                    ConfidenceBadge(confidence: audio.trackingState.confidence)
                }
                .font(.subheadline)

                HStack(spacing: 14) {
                    Text("BPM \(audio.trackingState.bpm, specifier: "%.0f")")
                    Text("Beat \(audio.trackingState.beatInMeasure + 1, specifier: "%.0f")")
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
            .disabled(currentPageIndex >= document.sortedPages.count - 1)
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
        guard currentPageIndex < document.sortedPages.count - 1 else { return }
        currentPageIndex += 1
        if manual {
            resetToCurrentPage()
        }
    }

    private func resetToCurrentPage() {
        lastAutomaticTurnMeasure = nil
        audio.reset(toPage: currentPageIndex)
    }

    private func handlePageTurn(for state: TrackingState) {
        guard state.isRunning,
              PageTurnController.shouldTurnPage(
                document: document,
                currentPageIndex: currentPageIndex,
                currentMeasureIndex: state.currentMeasureIndex,
                confidence: state.confidence
              ),
              lastAutomaticTurnMeasure != state.currentMeasureIndex
        else {
            return
        }

        lastAutomaticTurnMeasure = state.currentMeasureIndex
        nextPage(manual: false)
    }
}

struct PerformanceOverlay: View {
    let page: ScorePage
    let imageSize: CGSize
    let currentMeasureIndex: Int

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
        }
        .frame(width: imageSize.width, height: imageSize.height)
    }
}
