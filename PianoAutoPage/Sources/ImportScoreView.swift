import PhotosUI
import SwiftUI

struct ImportScoreView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ScoreLibrary

    @State private var title = ""
    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("乐谱信息") {
                    TextField("标题", text: $title)
                    Picker("默认拍号", selection: .constant(TimeSignature.fourFour)) {
                        ForEach(TimeSignature.common) { signature in
                            Text(signature.displayName).tag(signature)
                        }
                    }
                    .disabled(true)
                }

                Section("相册图片") {
                    PhotosPicker(
                        selection: $selectedItems,
                        maxSelectionCount: 30,
                        matching: .images
                    ) {
                        Label("选择乐谱图片", systemImage: "photo.on.rectangle")
                    }

                    Text(selectedItems.isEmpty ? "尚未选择图片" : "已选择 \(selectedItems.count) 张图片")
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("导入乐谱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .disabled(isImporting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isImporting ? "导入中" : "创建") {
                        Task {
                            await importScore()
                        }
                    }
                    .disabled(isImporting || selectedItems.isEmpty)
                }
            }
        }
    }

    private func importScore() async {
        isImporting = true
        errorMessage = nil
        defer { isImporting = false }

        do {
            var imageData: [Data] = []
            for item in selectedItems {
                if let data = try await item.loadTransferable(type: Data.self) {
                    imageData.append(data)
                }
            }
            _ = try library.createDocument(title: title, imageData: imageData)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
