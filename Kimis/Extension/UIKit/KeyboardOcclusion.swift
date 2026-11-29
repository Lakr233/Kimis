import UIKit

/// Local geometry for manually laid out input screens. The probe makes changes
/// to the keyboard guide participate in the controller's normal layout pass.
/// An undocked keyboard is an obstacle, not a bottom inset for the whole screen.
final class KeyboardOcclusion {
    private let guide: UIKeyboardLayoutGuide

    init(in view: UIView) {
        guide = view.keyboardLayoutGuide
        guide.followsUndockedKeyboard = true

        let probe = UIView()
        probe.translatesAutoresizingMaskIntoConstraints = false
        probe.isUserInteractionEnabled = false
        probe.accessibilityElementsHidden = true
        view.addSubview(probe)
        NSLayoutConstraint.activate([
            probe.topAnchor.constraint(equalTo: guide.topAnchor),
            probe.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            probe.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            probe.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        ])
    }

    /// Intersecting with the safe area excludes the guide's resting strip when
    /// there is no software keyboard (including Catalyst and hardware input).
    func frame(in safeArea: CGRect) -> CGRect {
        let overlap = guide.layoutFrame.intersection(safeArea)
        return overlap.isEmpty ? .null : overlap
    }

    func dockedTop(in safeArea: CGRect) -> CGFloat? {
        let overlap = frame(in: safeArea)
        guard !overlap.isNull, overlap.width >= safeArea.width - 1,
              overlap.maxY >= safeArea.maxY - 1
        else { return nil }
        return overlap.minY
    }
}
