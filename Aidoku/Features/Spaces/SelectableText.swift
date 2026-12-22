import SwiftUI

/// Text of an article that reports what is selected in it.
struct SelectableText: UIViewRepresentable {
    let text: String
    @Binding var selection: String

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UITextView {
        let view = FittingTextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard view.text != text else { return }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        view.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label, .paragraphStyle: style
        ])
        view.invalidateIntrinsicContentSize()
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        private let selection: Binding<String>

        init(selection: Binding<String>) { self.selection = selection }

        func textViewDidChangeSelection(_ view: UITextView) {
            let selected = (view.text as NSString).substring(with: view.selectedRange)
            guard selected != selection.wrappedValue else { return }
            // the selection also changes while the view updates
            Task { @MainActor in selection.wrappedValue = selected }
        }
    }
}

/// As high as its text needs for the width it gets.
private final class FittingTextView: UITextView {
    private var width: CGFloat = 0

    override var intrinsicContentSize: CGSize {
        let fitting = sizeThatFits(CGSize(width: width > 0 ? width : 320, height: .greatestFiniteMagnitude))
        return CGSize(width: UIView.noIntrinsicMetric, height: fitting.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != width else { return }
        width = bounds.width
        invalidateIntrinsicContentSize()
    }
}
