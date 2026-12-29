//
//  EditorTextViewController.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2016-06-18.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
//  © 2014-2026 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import Combine
import SwiftUI
import ControlUI
import CharacterInfo
import Defaults
import Invisible
import LineEnding
import StringUtils
import SyntaxFormat
import TextClipping
import TextEditing
import ValueRange

final class EditorTextViewController: NSViewController, NSServicesMenuRequestor, NSTextViewDelegate {
    
    // MARK: Enums
    
    private enum SerializationKey {
        
        static let showsAdvancedCounter = "showsAdvancedCounter"
    }
    
    
    // MARK: Public Properties
    
    @ViewLoading private(set) var textView: EditorTextView
    
    
    // MARK: Private Properties
    
    private let document: Document
    
    @ViewLoading private var lineNumberView: LineNumberView
    private weak var advancedCounterView: NSView?
    private weak var presentationLockBanner: NSView?
    
    private var observers: Set<AnyCancellable> = []
    
    
    // MARK: Lifecycle
    
    init(document: Document) {
        
        self.document = document
        
        super.init(nibName: nil, bundle: nil)
        
        // set identifier for state restoration
        self.identifier = NSUserInterfaceItemIdentifier("EditorTextViewController")
    }
    
    
    required init?(coder: NSCoder) {
        
        fatalError("init(coder:) has not been implemented")
    }
    
    
    isolated deinit {
        // detach layoutManager safely
        guard
            let textStorage = self.textView.textStorage,
            let layoutManager = self.textView.layoutManager
        else { return assertionFailure() }
        
        textStorage.removeLayoutManager(layoutManager)
    }
    
    
    override func loadView() {
        
        let textView = EditorTextView(
            textStorage: self.document.textStorage,
            lineEndingScanner: self.document.lineEndingScanner
        )
        textView.delegate = self
        textView.accessibilityHelpProvider = { [weak self] in self?.editorAccessibilityHelp }
        
        let scrollView = BidiScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.usesModernOverlayScroller = true
        scrollView.documentView = textView
        scrollView.identifier = NSUserInterfaceItemIdentifier("EditorScrollView")
        scrollView.contentView.wantsLayer = true
        scrollView.contentView.layer?.masksToBounds = true
        textView.wantsLayer = true
        textView.layer?.masksToBounds = true
        
        let lineNumberView = LineNumberView(textView: textView)
        
        let stackView = NSStackView(views: [lineNumberView, scrollView])
        stackView.spacing = 0
        stackView.distribution = .fill
        
        self.view = stackView
        self.lineNumberView = lineNumberView
        self.textView = textView
    }
    
    
    override func viewDidLoad() {
        
        super.viewDidLoad()
        
        let defaults = UserDefaults.standard
        self.observers = [
            // apply user settings to the text view
            defaults.publisher(for: .lineHeight, initial: true)
                .assign(to: \.lineHeight, on: self.textView),
            defaults.publisher(for: .tabWidth, initial: true)
                .assign(to: \.tabWidth, on: self.textView),
            
            defaults.publisher(for: .autoExpandTab, initial: true)
                .assign(to: \.isAutomaticTabExpansionEnabled, on: self.textView),
            defaults.publisher(for: .autoIndent, initial: true)
                .assign(to: \.isAutomaticIndentEnabled, on: self.textView),
            defaults.publisher(for: .trimsWhitespaceOnlyLines, initial: true)
                .assign(to: \.trimsWhitespaceOnlyLines, on: self.textView),
            defaults.publisher(for: .indentWithTabKey, initial: true)
                .assign(to: \.indentsWithTabKey, on: self.textView),
            defaults.publisher(for: .autoTrimsTrailingWhitespace, initial: true)
                .assign(to: \.isAutomaticWhitespaceTrimmingEnabled, on: self.textView),
            
            Publishers.MergeMany(Invisible.allCases.map(\.visibilityDefaultKey).uniqued.map { defaults.publisher(for: $0) })
                .merge(with: Just(true))  // initial setting
                .map { _ in defaults.shownInvisible }
                .assign(to: \.shownInvisibles, on: self.textView),
            defaults.publisher(for: .showIndentGuides, initial: true)
                .assign(to: \.showsIndentGuides, on: self.textView),
            defaults.publisher(for: .enablesHangingIndent, initial: true)
                .assign(to: \.isHangingIndentEnabled, on: self.textView),
            defaults.publisher(for: .hangingIndentWidth, initial: true)
                .assign(to: \.hangingIndentWidth, on: self.textView),
            
            defaults.publisher(for: .insertsCommentDelimitersAfterIndent, initial: true)
                .assign(to: \.commentsOutAfterIndent, on: self.textView),
            defaults.publisher(for: .appendsCommentSpacer, initial: true)
                .assign(to: \.appendsCommentSpacer, on: self.textView),
            
            defaults.publisher(for: .pageGuideColumn, initial: true)
                .assign(to: \.pageGuideColumn, on: self.textView),
            defaults.publisher(for: .overscrollRate, initial: true)
                .assign(to: \.overscrollRate, on: self.textView),
            defaults.publisher(for: .highlightCurrentLine, initial: true)
                .assign(to: \.highlightsCurrentLines, on: self.textView),
            defaults.publisher(for: .highlightBraces, initial: true)
                .assign(to: \.highlightsBraces, on: self.textView),
            defaults.publisher(for: .highlightSelectionInstance, initial: true)
                .assign(to: \.highlightsSelectionInstance, on: self.textView),
            defaults.publisher(for: .selectionInstanceHighlightDelay, initial: true)
                .assign(to: \.selectionInstanceHighlightDelay, on: self.textView),
            defaults.publisher(for: .usesCustomCursorColor, initial: true)
                .sink { [weak self] _ in self?.textView.refreshCursorColor() },
            defaults.publisher(for: .customCursorColorHex, initial: true)
                .sink { [weak self] _ in self?.textView.refreshCursorColor() },
            NotificationCenter.default.publisher(for: NSDocument.DidChangeFileURLMessage.name, object: self.document)
                .sink { [weak self] _ in
                    guard let self else { return }
                    (self.textView.layoutManager as? LayoutManager)?.inlineImageDocumentURL = self.document.fileURL
                    self.textView.needsDisplay = true
                },
            
            // observe document setting changes
            self.document.$syntaxName
                .sink { [weak self] _ in self?.applySyntax() },
            self.document.$lineEnding
                .assign(to: \.lineEnding, on: self.textView),
            self.document.$mode
                .map(ModeManager.shared.setting(for:))
                .sink { [weak self] in self?.textView.applyMode($0) },
            self.document.$isEditable
                .removeDuplicates()
                .sink { [weak self] editable in self?.applyDocumentEditableState(editable) },
            defaults.publisher(for: .vimMode, initial: true)
                .removeDuplicates()
                .sink { [weak self] enabled in self?.textView.applyVimModeSetting(enabled) },
            
            // observe text orientation for line number view
            self.textView.publisher(for: \.layoutOrientation, options: .initial)
                .sink { [weak self] orientation in
                    (self?.view as? NSStackView)?.orientation = switch orientation {
                        case .horizontal: .horizontal
                        case .vertical: .vertical
                        @unknown default: fatalError()
                    }
                    self?.lineNumberView.orientation = orientation
                },
            
            // let accessory views' position follow the writing direction
            self.textView.publisher(for: \.baseWritingDirection, options: .initial)
                .removeDuplicates()
                .map { ($0 == .rightToLeft) ? NSUserInterfaceLayoutDirection.rightToLeft : .leftToRight }
                .sink { [weak self] direction in
                    self?.view.userInterfaceLayoutDirection = direction
                    (self?.textView.enclosingScrollView as? BidiScrollView)?.contentDirection = direction
                    self?.lineNumberView.layoutDirection = direction
                },
        ]
        
        if #unavailable(macOS 26) {
            // toggle visibility of the separator of the line number view
            UserDefaults.standard.publisher(for: .showLineNumberSeparator, initial: true)
                .assign(to: \.drawsSeparator, on: self.lineNumberView)
                .store(in: &observers)
        }
        
        self.applyDocumentEditableState(self.document.isEditable)
    }
    
    
    private func applyDocumentEditableState(_ editable: Bool) {
        
        self.textView.applyEditableLockState(editable)
        
        if editable {
            self.presentationLockBanner?.removeFromSuperview()
            self.presentationLockBanner = nil
            return
        }
        
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              self.presentationLockBanner == nil
        else { return }
        
        let pill = NSHostingView(rootView: PresentationLockBannerView { [weak self] in
            self?.document.isEditable = true
        })
        pill.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(pill)
        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: self.view.topAnchor, constant: 10),
            pill.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -18),
        ])
        self.presentationLockBanner = pill
    }
    
    
    override func encodeRestorableState(with coder: NSCoder, backgroundQueue queue: OperationQueue) {
        
        super.encodeRestorableState(with: coder, backgroundQueue: queue)
        
        if self.advancedCounterView != nil {
            coder.encode(true, forKey: SerializationKey.showsAdvancedCounter)
        }
    }
    
    
    override func restoreState(with coder: NSCoder) {
        
        super.restoreState(with: coder)
        
        if coder.decodeBool(forKey: SerializationKey.showsAdvancedCounter) {
            self.showAdvancedCharacterCounter()
        }
    }
    
    
    // MARK: View Controller
    
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        
        // accept continuity camera
        //   - Take Photo: .jpeg, .tiff
        //   - Scan Documents: .pdf, .tiff
        //   - Sketch: .png
        if let returnType, NSImage.imageTypes.contains(returnType.rawValue), self.textView.isEditable {
            return (returnType != .png) ? self : nil
        }
        
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }
    
    
    // MARK: Services Menu Requestor
    
    nonisolated func readSelection(from pboard: NSPasteboard) -> Bool {
        
        // scan from continuity camera
        if pboard.canReadItem(withDataConformingToTypes: NSImage.imageTypes),
           let image = NSImage(pasteboard: pboard)
        {
            Task { @MainActor in
                self.popoverLiveText(image: image)
            }
            
            return true
        }
        
        return false
    }
    
    
    // MARK: Text View Delegate
    
    func undoManager(for view: NSTextView) -> UndoManager? {
        
        self.document.undoManager
    }
    
    
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        
        if textView.undoManager?.isUndoing == true { return true }  // = undo
        
        guard let textView = textView as? EditorTextView else { return true }
        
        if textView.isApprovedTextChange { return true }
        
        // standardize line endings to the document line ending
        if let replacementString,  // = only attributes changed
           replacementString.lineEndingRanges().contains(where: { $0.value != textView.lineEnding })
        {
            return !textView.replace(with: replacementString.replacingLineEndings(with: textView.lineEnding),
                                     range: affectedCharRange, selectedRange: nil)
        }
        
        return true
    }
    
    
    func textView(_ textView: NSTextView, shouldChangeTypingAttributes oldTypingAttributes: [String: Any] = [:], toAttributes newTypingAttributes: [NSAttributedString.Key: Any] = [:]) -> [NSAttributedString.Key: Any] {
        
        var attributes = newTypingAttributes
        attributes.removeValue(forKey: .cotTextHighlight)
        return attributes
    }
    
    
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        
        // Insert "Inspect Character" right after the primary edit/highlight group so Cut/Copy/Paste stay contiguous.
        if self.textView.selectsSingleCharacter == true {
            let inspectItem = NSMenuItem(
                title: String(localized: "Inspect Character", table: "MainMenu"),
                systemImage: "character.bubble",
                action: #selector(showSelectionInfo)
            )
            if let firstSep = menu.items.firstIndex(where: \.isSeparatorItem) {
                var insertIndex = firstSep + 1
                if insertIndex < menu.items.count, menu.items[insertIndex].view != nil {
                    insertIndex += 1
                    if insertIndex < menu.items.count, menu.items[insertIndex].isSeparatorItem {
                        insertIndex += 1
                    }
                }
                menu.insertItem(inspectItem, at: insertIndex)
            } else {
                menu.addItem(.separator())
                menu.addItem(inspectItem)
            }
        }
        
        return menu
    }
    
    
    func textViewDidChangeSelection(_ notification: Notification) {
        
        guard
            let textView = notification.object as? NSTextView,
            !textView.hasMarkedText()
        else { return }
        
        self.document.updateSelectedRanges(textView.selectedRanges.map(\.rangeValue))
    }
    
    
    // MARK: Action Messages
    
    /// Shows the Go To sheet.
    @IBAction func gotoLocation(_ sender: Any?) {
        
        let textView = self.textView
        let string = textView.string
        let lineNumber = string.lineNumber(at: textView.selectedRange.location)
        let lineCount = (string as NSString).substring(with: textView.selectedRange).numberOfLines
        let lineRange = FuzzyRange(location: lineNumber, length: lineCount)
        
        let view = GoToLineView(lineRange: lineRange) { lineRange in
            guard let range = textView.string.rangeForLine(in: lineRange) else { return false }
            
            textView.select(range: range)
            
            return true
        }
        let viewController = NSHostingController(rootView: view)
        viewController.rootView.dismiss = { [weak viewController] in viewController?.dismiss(nil) }
        
        self.presentAsSheet(viewController)
    }
    
    
    /// Shows the Unicode input view.
    @IBAction func showUnicodeInputPanel(_ sender: Any?) {
        
        let textView = self.textView
        let view = UnicodeInputView { character in
            // flag to skip line ending sanitization
            textView.isApprovedTextChange = true
            defer { textView.isApprovedTextChange = false }
            
            textView.replace(with: String(character), range: textView.rangeForUserTextChange, selectedRange: nil)
        }
        let viewController = NSHostingController(rootView: view)
        viewController.view.frame.size = viewController.view.intrinsicContentSize
        
        let positioningRect = textView.boundingRect(for: textView.selectedRange)?.insetBy(dx: -1, dy: -1) ?? .zero
        let edge: NSRectEdge = (textView.layoutOrientation == .vertical) ? .maxX : .minY
        
        textView.scrollRangeToVisible(textView.selectedRange)
        self.present(viewController, asPopoverRelativeTo: positioningRect, of: textView, preferredEdge: edge, behavior: .transient)
    }
    
    
    /// Shows the advanced counter.
    @IBAction func toggleAdvancedCounter(_ sender: Any?) {
        
        // hide counter
        if self.advancedCounterView != nil {
            return self.dismissAdvancedCharacterCounter()
        }
        
        // show counter
        let sheetView = CharacterCountOptionsSheetView { [weak self] in
            self?.showAdvancedCharacterCounter()
        }
        let optionViewController = NSHostingController(rootView: sheetView)
        optionViewController.rootView.dismiss = { [weak optionViewController] in optionViewController?.dismiss(nil) }
        
        self.presentAsSheet(optionViewController)
    }
    
    
    /// Shows the character information by popover.
    @IBAction func showSelectionInfo(_ sender: Any?) {
        
        guard
            self.textView.selectsSingleCharacter,
            let character = self.textView.selectedString.first
        else { return assertionFailure() }
        
        let characterInfo = CharacterInfo(character: character)
        let popoverController = DetachablePopoverViewController()
        popoverController.view = NSHostingView(rootView: CharacterInspectorView(info: characterInfo))
        popoverController.view.frame.size = popoverController.view.intrinsicContentSize
        
        let textView = self.textView
        let positioningRect = textView.boundingRect(for: textView.selectedRange)?.insetBy(dx: -4, dy: -4) ?? .zero
        
        textView.scrollRangeToVisible(textView.selectedRange)
        textView.showFindIndicator(for: textView.selectedRange)
        self.present(popoverController, asPopoverRelativeTo: positioningRect, of: textView, preferredEdge: .minY, behavior: .semitransient)
    }
    
    
    // MARK: Public Methods
    
    /// The visibility of the line number view.
    var showsLineNumber: Bool {
        
        get { self.lineNumberView.isHidden == false }
        set { self.lineNumberView.isHidden = !newValue }
    }
    
    
    // MARK: Private Methods
    
    /// The accessibility help text for the editor text view.
    private var editorAccessibilityHelp: String? {
        
        let counter = self.document.counter
        let components = CountType.allCases
            .filter { counter.statusBarRequirements.contains($0.counterTypes) }
            .compactMap { type in
                counter.result.formattedValue(type: type, forAccessibility: true)
                    .map { "\(type.label): \($0)" }
            }
        
        return components.isEmpty ? nil : components.joined(separator: ", ")
    }
    
    
    /// Applies syntax to the inner text view.
    private func applySyntax() {
        
        let syntax = self.document.syntaxController.syntax
        self.textView.commentDelimiters = syntax.commentDelimiters
        self.textView.indentTokens = syntax.indentation.blockDelimiters.compactMap {
            IndentToken(begin: $0.begin, end: $0.end, ignoreCase: $0.ignoreCase)
        }
        self.textView.quoteDelimiters = syntax.stringDelimiters + syntax.characterDelimiters
        self.textView.syntaxCompletionWords = syntax.completionWords
        
        let supportsInlineImages = PlainTextInlineImageStore.supportsInlineImages(syntaxName: self.document.syntaxName)
        let inlineImagesPref = UserDefaults.standard.object(forKey: CotLocalDatabase.ConfigKey.plainTextInlineImagesEnabled) == nil
            ? true
            : UserDefaults.standard.bool(forKey: CotLocalDatabase.ConfigKey.plainTextInlineImagesEnabled)
        let layoutManager = self.textView.layoutManager as? LayoutManager
        layoutManager?.inlineImageDocumentURL = self.document.fileURL
        layoutManager?.rendersPlainTextInlineImages = supportsInlineImages && inlineImagesPref
        self.textView.needsDisplay = true
    }
    
    
    /// Shows a popover indicating the given image and live text detection.
    ///
    /// - Parameter image: The image to scan text.
    private func popoverLiveText(image: NSImage) {
        
        let textView = self.textView
        let rootView = LiveTextInsertionView(image: image) { [weak textView] string in
            guard let textView else { return }
            textView.replace(with: string, range: textView.selectedRange, selectedRange: nil)
        }
        let viewController = NSHostingController(rootView: rootView)
        viewController.sizingOptions = .preferredContentSize
        viewController.rootView.dismiss = { [weak viewController] in viewController?.dismiss(nil) }
        
        let positioningRect = textView.boundingRect(for: textView.selectedRange)?.insetBy(dx: -1, dy: -1) ?? .zero
        
        textView.scrollRangeToVisible(textView.selectedRange)
        self.present(viewController, asPopoverRelativeTo: positioningRect, of: textView, preferredEdge: .maxY, behavior: .transient)
    }
    
    
    /// Hides the existing advanced character counter.
    private func dismissAdvancedCharacterCounter() {
        
        guard let counterView = self.advancedCounterView else { return assertionFailure() }
        
        NSAnimationContext.withTiming(duration: AnimationConstants.fast, timingFunction: AnimationConstants.easeOut) {
            counterView.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                counterView.removeFromSuperview()
            }
        }
        
        self.invalidateRestorableState()
    }
    
    
    /// Sets and shows advanced character counter.
    private func showAdvancedCharacterCounter() {
        
        let textView = self.textView
        let counter = AdvancedCharacterCounter()
        counter.observe(textView: textView)
        let rootView = AdvancedCharacterCounterView(counter: counter) { [weak self] in
            self?.dismissAdvancedCharacterCounter()
        }
        let counterView = DraggableHostingView(rootView: rootView)
        counterView.translatesAutoresizingMaskIntoConstraints = false
        
        self.view.addSubview(counterView)
        self.advancedCounterView = counterView
        
        if textView.layoutOrientation == .horizontal, textView.baseWritingDirection != .rightToLeft {
            counterView.frame.origin.x = self.view.frame.width - counterView.frame.width
        }
        
        self.invalidateRestorableState()
    }
}


extension EditorTextViewController: NSUserInterfaceValidations {
    
    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        
        switch item.action {
            case #selector(showUnicodeInputPanel):
                return self.textView.isEditable
            case #selector(toggleAdvancedCounter):
                (item as? NSMenuItem)?.title = (self.advancedCounterView == nil)
                    ? String(localized: "Advanced Character Count…", table: "AdvancedCharacterCount", comment: "menu item")
                    : String(localized: "Stop Advanced Character Count", table: "AdvancedCharacterCount", comment: "menu item")
                return true
                
            case #selector(showSelectionInfo):
                return self.textView.selectsSingleCharacter == true
                
            case nil:
                return false
                
            default:
                return true
        }
    }
}


extension EditorTextViewController: EditorTextView.Delegate {
    
    /// Inserts string representation of dropped files applying the user's file drop snippets.
    ///
    /// - Parameter urls: The file URLs of dropped files.
    /// - Returns: Whether the file drop was performed.
    func editorTextView(_ textView: EditorTextView, readDroppedURLs urls: [URL]) -> Bool {
        
        guard !urls.isEmpty else { return false }
        
        let fileDropItems = UserDefaults.standard[.fileDropArray].map(FileDropItem.init(dictionary:))
        let inlineImagesPref = UserDefaults.standard.object(forKey: CotLocalDatabase.ConfigKey.plainTextInlineImagesEnabled) == nil
            ? true
            : UserDefaults.standard.bool(forKey: CotLocalDatabase.ConfigKey.plainTextInlineImagesEnabled)
        let supportsInlineImages = inlineImagesPref
            && PlainTextInlineImageStore.supportsInlineImages(syntaxName: self.document.syntaxName)
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp"]
        let hasDroppableInlineImage = supportsInlineImages
            && urls.contains(where: { imageExtensions.contains($0.pathExtension.lowercased()) })
        
        guard !fileDropItems.isEmpty || hasDroppableInlineImage else { return false }
        
        // If all dropped items are images in Plain Text or Markdown, insert cleanly on dedicated lines.
        if supportsInlineImages,
           urls.allSatisfy({ imageExtensions.contains($0.pathExtension.lowercased()) })
        {
            var insertedAny = false
            for url in urls {
                if let stored = PlainTextInlineImageStore.shared.storeImageFile(at: url, for: self.document.fileURL) {
                    textView.insertInlineImageTokenCleanly(stored.token)
                    insertedAny = true
                }
            }
            if insertedAny {
                return true
            }
        }
        
        let replacementString = urls.reduce(into: "") { string, url in
            if url.pathExtension == TextClipping.pathExtension, let textClipping = try? TextClipping(contentsOf: url) {
                string += textClipping.string
                return
            }
            
            // In Plain Text and Markdown modes, embed dropped images seamlessly as inline image tokens
            if supportsInlineImages,
               imageExtensions.contains(url.pathExtension.lowercased()),
               let stored = PlainTextInlineImageStore.shared.storeImageFile(at: url, for: self.document.fileURL)
            {
                if !string.isEmpty {
                    string += textView.lineEnding.string
                }
                string += stored.token
                return
            }
            
            if let fileDropItem = fileDropItems.first(where: { $0.supports(extension: url.pathExtension, scope: self.document.syntaxName) }) {
                string += fileDropItem.dropText(forFileURL: url, documentURL: self.document.fileURL)
                return
            }
            
            // just insert the absolute path if no specific setting for the file type was found
            // -> This is the default behavior of NSTextView by file dropping.
            if !string.isEmpty {
                string += textView.lineEnding.string
            }
            
            string += url.isFileURL ? url.path(percentEncoded: false) : url.absoluteString
        }
        
        guard !replacementString.isEmpty else { return true }
        
        let standardizedReplacementString = replacementString.replacingLineEndings(with: textView.lineEnding)
        
        // insert snippets to view
        guard textView.shouldChangeText(in: textView.rangeForUserTextChange, replacementString: standardizedReplacementString) else { return false }
        
        textView.replaceCharacters(in: textView.rangeForUserTextChange, with: standardizedReplacementString)
        textView.didChangeText()
        
        return true
    }
}


extension EditorTextViewController: NSFontChanging {
    
    // MARK: Font Changing Methods
    
    /// Restricts items in the font panel toolbar.
    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {
        
        [.collection, .face, .size]
    }
}


// MARK: Extensions

private extension EditorTextView {
    
    /// Updates the settings for the given mode.
    ///
    /// - Parameter mode: The mode options to apply.
    func applyMode(_ mode: ModeOptions) {
        
        self.defaultFontType = mode.fontType
        self.setFont(type: mode.fontType)
        
        self.smartInsertDeleteEnabled = mode.smartInsertDelete
        self.isAutomaticDashSubstitutionEnabled = mode.automaticDashSubstitution
        self.isAutomaticQuoteSubstitutionEnabled = mode.automaticQuoteSubstitution
        self.isAutomaticTextReplacementEnabled = mode.automaticTextReplacement
        self.isAutomaticPeriodSubstitutionEnabled = mode.automaticPeriodSubstitution
        self.isAutomaticSymbolBalancingEnabled = mode.automaticSymbolBalancing
        
        self.isContinuousSpellCheckingEnabled = mode.continuousSpellChecking
        self.isGrammarCheckingEnabled = mode.grammarChecking
        self.isAutomaticSpellingCorrectionEnabled = mode.automaticSpellingCorrection
        self.isAutomaticLinkDetectionEnabled = false
        
        self.completionWordTypes = mode.completionWordTypes
        self.isAutomaticCompletionEnabled = mode.automaticCompletion && !mode.completionWordTypes.isEmpty
    }
}


// MARK: -

private extension MultiCursorEditing {
    
    var selectsSingleCharacter: Bool {
        
        !self.hasMultipleInsertions && self.selectedString.compareCount(with: 1) == .equal
    }
}


private struct PresentationLockBannerView: View {
    
    let onUnlock: () -> Void
    
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.orange)
            
            Text(AppLanguage.text("只读锁定中 · 防误改", en: "Presentation Lock · Read-Only"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
            
            Button(action: self.onUnlock) {
                Text(AppLanguage.text("解锁", en: "Unlock"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
    }
}
