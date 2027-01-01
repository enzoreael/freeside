import SwiftUI

/// Keeps a sheet still when something on it is tapped.
///
/// iOS lets the whole glass of a sheet stretch and light up with every touch. On a sheet full of buttons it looks as if the
/// shape jumps. This takes only that effect off, dragging the sheet down still works. If the name ever changes in iOS the
/// effect comes back, nothing worse.
struct KeepsStill: UIViewRepresentable {
    func makeUIView(context: Context) -> Finder { Finder() }
    func updateUIView(_ view: Finder, context: Context) { view.calm() }

    final class Finder: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            calm()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            calm()
        }

        /// Up from the background to the view that holds the whole sheet.
        func calm() {
            var view = superview
            while let here = view, !(here is UIWindow) {
                for interaction in here.interactions where String(describing: type(of: interaction)).contains("FlexInteraction") {
                    here.removeInteraction(interaction)
                }
                view = here.superview
            }
        }
    }
}
