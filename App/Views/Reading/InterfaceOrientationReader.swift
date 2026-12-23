import SwiftUI
import UIKit

/// Reports the window's interface orientation, which SwiftUI does not. A wide window on an upright iPad is still in
/// portrait, so its size alone does not tell.
struct InterfaceOrientationReader: UIViewRepresentable {
    let onChange: (UIInterfaceOrientation) -> Void

    func makeUIView(context: Context) -> OrientationView { OrientationView() }

    func updateUIView(_ view: OrientationView, context: Context) {
        view.onChange = onChange
        view.setNeedsLayout()
    }

    final class OrientationView: UIView {
        var onChange: ((UIInterfaceOrientation) -> Void)?
        private var orientation = UIInterfaceOrientation.unknown

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        private func report() {
            guard let scene = window?.windowScene else { return }
            let current = if #available(iOS 26, *) { scene.effectiveGeometry.interfaceOrientation } else { scene.interfaceOrientation }
            guard current != orientation else { return }
            orientation = current
            // SwiftUI state must not change during layout.
            Task { [weak self] in
                guard self?.orientation == current else { return }
                self?.onChange?(current)
            }
        }
    }
}
