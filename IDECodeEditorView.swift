
import SwiftUI
import UIKit

struct CodeEditorView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    
    private let editorFont = UIFont.monospacedSystemFont(
        ofSize: 17,
        weight: .regular
    )
    
    var body: some View {
        IDETextView(
            text: $text,
            isFocused: $isFocused,
            font: editorFont
        )
    }
}

// MARK: - Text Editor Wrapper

private struct IDETextView: UIViewRepresentable {
    
    @Binding var text: String
    @Binding var isFocused: Bool
    
    let font: UIFont
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    // MARK: Create View
    
    func makeUIView(context: Context) -> IDEEditorContainerView {
        
        let container = IDEEditorContainerView()
        
        let textView = container.textView
        
        textView.delegate = context.coordinator
        let accessory = UIToolbar()
        accessory.sizeToFit()
        
        let flexSpace = UIBarButtonItem(
            barButtonSystemItem: .flexibleSpace,
            target: nil,
            action: nil
        )
        
        let doneButton = UIBarButtonItem(
            title: "Done",
            style: .done,
            target: context.coordinator,
            action: #selector(Coordinator.dismissKeyboard)
        )
        
        accessory.items = [flexSpace, doneButton]
        textView.inputAccessoryView = accessory
        textView.font = font
        textView.textColor = .label
        textView.tintColor = .label
        
        textView.backgroundColor = .clear
        
        textView.isEditable = true
        textView.isSelectable = true
        textView.isScrollEnabled = true
        
        // MARK: Text Layout
        
        textView.textContainer.widthTracksTextView = true
        textView.textContainer.heightTracksTextView = false
        
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.maximumNumberOfLines = 0
        textView.textContainer.lineBreakMode = .byWordWrapping
        
        textView.textContainerInset = UIEdgeInsets(
            top: 8,
            left: 8,
            bottom: 8,
            right: 8
        )
        
        // MARK: Scrolling
        
        textView.alwaysBounceVertical = true
        textView.alwaysBounceHorizontal = false
        
        textView.showsVerticalScrollIndicator = true
        textView.showsHorizontalScrollIndicator = false
        
        textView.isDirectionalLockEnabled = false
        
        textView.contentInsetAdjustmentBehavior = .never
        textView.keyboardDismissMode = .none
        
        // MARK: Keyboard
        
        textView.autocorrectionType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        
        textView.text = text
        
        container.configure(
            font: font,
            text: text
        )
        
        context.coordinator.container = container
        
        if isFocused {
            DispatchQueue.main.async {
                textView.becomeFirstResponder()
            }
        }
        
        return container
    }
    
    // MARK: Update View
    
    func updateUIView(
        _ container: IDEEditorContainerView,
        context: Context
    ) {
        
        context.coordinator.parent = self
        context.coordinator.container = container
        
        let textView = container.textView
        
        if textView.text != text {
            
            let selectedRange = textView.selectedRange
            
            textView.text = text
            
            let textLength = (text as NSString).length
            
            let location = min(
                selectedRange.location,
                textLength
            )
            
            let length = min(
                selectedRange.length,
                textLength - location
            )
            
            textView.selectedRange = NSRange(
                location: location,
                length: length
            )
        }
        
        container.configure(
            font: font,
            text: text
        )
        
        if isFocused && !textView.isFirstResponder {
            textView.becomeFirstResponder()
        }
        
        if !isFocused && textView.isFirstResponder {
            textView.resignFirstResponder()
        }
    }
    
    // MARK: Coordinator
    
    final class Coordinator: NSObject, UITextViewDelegate {
        
        var parent: IDETextView
        
        weak var container: IDEEditorContainerView?
        
        init(_ parent: IDETextView) {
            self.parent = parent
        }
        @objc func dismissKeyboard() {
            container?.textView.resignFirstResponder()
            parent.isFocused = false
        }
        // MARK: Text Changed
        
        func textViewDidChange(_ textView: UITextView) {
            
            if parent.text != textView.text {
                parent.text = textView.text
            }
            
            container?.refreshLineNumbers()
        }
        
        // MARK: Scroll Changed
        
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            container?.refreshLineNumbers()
        }
        
        // MARK: Layout Changed
        
        func textViewDidChangeSelection(_ textView: UITextView) {
            container?.refreshLineNumbers()
        }
        
        // MARK: Focus
        
        func textViewDidBeginEditing(_ textView: UITextView) {
            
            if !parent.isFocused {
                parent.isFocused = true
            }
        }
        
        func textViewDidEndEditing(_ textView: UITextView) {
            
            if parent.isFocused {
                parent.isFocused = false
            }
        }
    }
}

// MARK: - Editor Container

private final class IDEEditorContainerView: UIView {
    
    let textView = UITextView()
    
    private let lineNumberView = IDELineNumberView()
    
    private var gutterWidth: CGFloat = 36
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        clipsToBounds = true
        
        textView.translatesAutoresizingMaskIntoConstraints = true
        lineNumberView.translatesAutoresizingMaskIntoConstraints = true
        
        addSubview(textView)
        addSubview(lineNumberView)
        
        lineNumberView.isUserInteractionEnabled = false
        
        lineNumberView.backgroundColor = .clear
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // MARK: Configure
    
    func configure(
        font: UIFont,
        text: String
    ) {
        
        let lineCount = max(
            text.components(separatedBy: "\n").count,
            1
        )
        
        let digitCount = String(lineCount).count
        
        let newWidth = CGFloat(digitCount) * 10.5 + 20
        
        let widthChanged = abs(newWidth - gutterWidth) > 0.5
        
        gutterWidth = newWidth
        
        lineNumberView.font = font
        lineNumberView.textColor = .secondaryLabel
        
        lineNumberView.text = text
        
        if widthChanged {
            setNeedsLayout()
        }
        
        refreshLineNumbers()
    }
    
    // MARK: Layout
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        let editorWidth = max(
            bounds.width - gutterWidth,
            1
        )
        
        lineNumberView.frame = CGRect(
            x: 0,
            y: 0,
            width: gutterWidth,
            height: bounds.height
        )
        
        textView.frame = CGRect(
            x: gutterWidth,
            y: 0,
            width: editorWidth,
            height: bounds.height
        )
        
        textView.textContainer.widthTracksTextView = true
        textView.textContainer.heightTracksTextView = false
        
        refreshLineNumbers()
    }
    
    // MARK: Refresh Line Numbers
    
    func refreshLineNumbers() {
        
        lineNumberView.text = textView.text
        
        lineNumberView.textView = textView
        
        lineNumberView.setNeedsDisplay()
    }
}

// MARK: - Line Number Drawing

private final class IDELineNumberView: UIView {
    
    weak var textView: UITextView?
    
    var font: UIFont = UIFont.monospacedSystemFont(
        ofSize: 17,
        weight: .regular
    )
    
    var textColor: UIColor = .secondaryLabel
    
    var text: String = ""
    
    override func draw(_ rect: CGRect) {
        
        guard let textView else {
            return
        }
        
        let layoutManager = textView.layoutManager
        let textContainer = textView.textContainer
        
        layoutManager.ensureLayout(
            for: textContainer
        )
        
        let nsText = text as NSString
        let length = nsText.length
        
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        
        let contentOffset = textView.contentOffset.y
        let topInset = textView.textContainerInset.top
        
        // Include blank lines and trailing newline.
        
        var lineStarts: [Int] = [0]
        
        if length > 0 {
            
            for index in 0..<length {
                
                if nsText.character(at: index) == 10 {
                    lineStarts.append(index + 1)
                }
            }
        }
        
        var previousLineBottom: CGFloat = 0
        
        for (index, lineStart) in lineStarts.enumerated() {
            
            let lineNumber = index + 1
            
            let lineY: CGFloat
            
            if lineStart < length {
                
                // Find the first visual fragment of this source line.
                
                let glyphIndex = layoutManager.glyphIndexForCharacter(
                    at: lineStart
                )
                
                if glyphIndex < layoutManager.numberOfGlyphs {
                    
                    let lineRect = layoutManager.lineFragmentRect(
                        forGlyphAt: glyphIndex,
                        effectiveRange: nil
                    )
                    
                    lineY = lineRect.minY
                    
                } else {
                    
                    lineY = previousLineBottom
                }
                
                // Find the final visual fragment of this source line.
                
                let lineEnd: Int
                
                if index + 1 < lineStarts.count {
                    lineEnd = lineStarts[index + 1]
                } else {
                    lineEnd = length
                }
                
                if lineEnd > lineStart {
                    
                    let lastCharacter = lineEnd - 1
                    
                    let lastGlyph = layoutManager.glyphIndexForCharacter(
                        at: lastCharacter
                    )
                    
                    if lastGlyph < layoutManager.numberOfGlyphs {
                        
                        let lastRect = layoutManager.lineFragmentRect(
                            forGlyphAt: lastGlyph,
                            effectiveRange: nil
                        )
                        
                        previousLineBottom = lastRect.maxY
                    }
                }
                
            } else {
                
                // Trailing empty line.
                
                lineY = previousLineBottom
            }
            
            let drawY = lineY + topInset - contentOffset
            
            let numberString = "\(lineNumber)" as NSString
            
            let numberSize = numberString.size(
                withAttributes: attributes
            )
            
            let drawX = bounds.width - 8 - numberSize.width
            
            let drawRect = CGRect(
                x: drawX,
                y: drawY,
                width: numberSize.width,
                height: font.lineHeight
            )
            
            if drawRect.intersects(bounds) {
                
                numberString.draw(
                    in: drawRect,
                    withAttributes: attributes
                )
            }
        }
    }
}
