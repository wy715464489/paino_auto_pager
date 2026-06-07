import SwiftUI
import UIKit

struct KeyboardCommandReader: UIViewControllerRepresentable {
    var onLeft: () -> Void
    var onRight: () -> Void

    func makeUIViewController(context: Context) -> KeyCommandViewController {
        let controller = KeyCommandViewController()
        controller.onLeft = onLeft
        controller.onRight = onRight
        return controller
    }

    func updateUIViewController(_ uiViewController: KeyCommandViewController, context: Context) {
        uiViewController.onLeft = onLeft
        uiViewController.onRight = onRight
    }
}

final class KeyCommandViewController: UIViewController {
    var onLeft: (() -> Void)?
    var onRight: (() -> Void)?

    override var canBecomeFirstResponder: Bool {
        true
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(left)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(right))
        ]
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    @objc private func left() {
        onLeft?()
    }

    @objc private func right() {
        onRight?()
    }
}
