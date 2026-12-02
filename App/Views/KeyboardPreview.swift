#if DEBUG
import SwiftUI
import UIKit

/// Simulator-only: shows the real TAOS keyboard view (compiled into the app for DEBUG)
/// at keyboard size, so its layout can be checked
/// without installing the keyboard. Launch with -kbPreview.
struct KeyboardPreview: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let host = UIViewController()
        let kb = KeyboardViewController()
        host.addChild(kb)
        kb.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.addSubview(kb.view)
        NSLayoutConstraint.activate([
            kb.view.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            kb.view.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            kb.view.bottomAnchor.constraint(equalTo: host.view.bottomAnchor),
        ])
        kb.didMove(toParent: host)
        return host
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}
#endif
