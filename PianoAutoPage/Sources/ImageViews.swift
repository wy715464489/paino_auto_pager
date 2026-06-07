import SwiftUI
import UIKit

struct ScoreImageView<Overlay: View>: View {
    let url: URL
    @ViewBuilder var overlay: (CGSize) -> Overlay

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                GeometryReader { proxy in
                    let imageSize = fittedImageSize(for: image.size, in: proxy.size)
                    ZStack {
                        Color(uiColor: .systemBackground)
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: imageSize.width, height: imageSize.height)
                            .overlay {
                                overlay(imageSize)
                            }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView("无法载入图片", systemImage: "photo", description: Text(url.lastPathComponent))
            }
        }
        .task(id: url) {
            image = UIImage(contentsOfFile: url.path)
        }
    }

    private func fittedImageSize(for imageSize: CGSize, in containerSize: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return containerSize
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }
}

struct ConfidenceBadge: View {
    let confidence: Double

    var body: some View {
        let color: Color = confidence >= 0.65 ? .green : (confidence >= 0.35 ? .orange : .red)
        Text("\(Int(confidence * 100))%")
            .font(.caption.monospacedDigit())
            .fontWeight(.semibold)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
    }
}
