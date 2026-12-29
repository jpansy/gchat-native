import AppKit

/// A bar above the chat with a hint, an optional action and a Dismiss button.
@MainActor
final class HintBar: NSVisualEffectView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let actionButton = NSButton(title: "", target: nil, action: nil)
    private let dismissButton = NSButton(title: "Dismiss", target: nil, action: nil)
    private var onAction: (() -> Void)?
    private var onDismiss: (() -> Void)?

    init() {
        super.init(frame: .zero)
        material = .headerView
        blendingMode = .withinWindow

        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for button in [actionButton, dismissButton] {
            button.bezelStyle = .push
            button.controlSize = .small
            button.target = self
        }
        actionButton.action = #selector(performAction)
        dismissButton.action = #selector(dismiss)

        let stack = NSStackView(views: [label, actionButton, dismissButton])
        stack.distribution = .fill
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(
        text: String, actionTitle: String?, onAction: (() -> Void)?, onDismiss: @escaping () -> Void
    ) {
        label.stringValue = text
        actionButton.title = actionTitle ?? ""
        actionButton.isHidden = actionTitle == nil
        self.onAction = onAction
        self.onDismiss = onDismiss
    }

    @objc private func performAction() {
        onAction?()
    }

    @objc private func dismiss() {
        onDismiss?()
    }
}
