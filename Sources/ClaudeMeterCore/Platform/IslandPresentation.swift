import Combine
import CoreGraphics

/// The link between the pill's window (IslandPanelController) and its content (IslandView).
/// The controller decides when the card opens, because the window has to grow first.
@MainActor
public final class IslandPresentation: ObservableObject {
    @Published var isExpanded = false
    /// See `PillGeometry.pillOffset`. Only applies while the window is card-sized.
    @Published var pillOffset: CGFloat = 0

    var onHover: ((Bool) -> Void)?

    public init() {}
}
