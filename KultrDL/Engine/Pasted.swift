import Foundation
import KultrDLCore
import UIKit
import UniformTypeIdentifiers

/**
 * The link in what was copied, for the Paste button. Apps copy links in
 * different ways: as a web address, as text, as both, or inside a sentence,
 * so every form is looked through. And iOS doesn't always hand the button
 * what was copied (KultrDL up to 1.6.0 then said there was no link), so
 * when nothing readable arrives, the clipboard itself is asked. iOS may ask
 * the user for permission at that point.
 */
enum Pasted {
    static let types: [UTType] = [.url, .utf8PlainText, .utf16PlainText, .plainText, .text, .html]

    enum Outcome {
        case link(String)
        /** Something was copied, without a link in it. */
        case noLink
        /** Nothing is copied. */
        case empty
        /** Something is copied, but iOS or the user didn't let KultrDL have it. */
        case refused
    }

    /**
     * To be called right in the button's action, not from a task of its own:
     * what the button hands over can only be asked for until the action
     * returns. The answer comes when it has arrived.
     */
    @MainActor
    static func read(_ items: [NSItemProvider], then answer: @escaping @MainActor (Outcome) -> Void) {
        let found = Found()
        let group = DispatchGroup()
        for (index, item) in (skipsButton ? [] : items).enumerated() {
            if item.canLoadObject(ofClass: URL.self) {
                group.enter()
                _ = item.loadObject(ofClass: URL.self) { url, problem in
                    found.add(url?.absoluteString, at: index * 100, problem)
                    group.leave()
                }
            }
            if item.canLoadObject(ofClass: String.self) {
                group.enter()
                _ = item.loadObject(ofClass: String.self) { text, problem in
                    found.add(text, at: index * 100 + 1, problem)
                    group.leave()
                }
            }
            // Whatever else was copied along: the bytes themselves, plain forms before web pages.
            for (n, form) in item.registeredTypeIdentifiers.prefix(20).enumerated() {
                group.enter()
                _ = item.loadDataRepresentation(forTypeIdentifier: form) { data, problem in
                    found.add(data, at: index * 100 + (isPage(form) ? 50 : 10) + n, problem)
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated {
                if let link = found.link {
                    answer(.link(link))
                } else if found.isReadable {
                    answer(.noLink)
                } else {
                    print("KultrDL: Paste: \(items.count) items handed over, nothing readable (\(found.problem ?? "no error")); asking the clipboard")
                    answer(clipboard())
                }
            }
        }
    }

    /** What the clipboard says when asked directly. Whether there is something on it can be told without permission. */
    @MainActor
    private static func clipboard() -> Outcome {
        let board = UIPasteboard.general
        guard board.numberOfItems > 0 else { return .empty }
        // Told without permission, unlike what it says.
        let hasText = board.hasURLs || board.hasStrings
        let texts = hasText ? (board.urls ?? []).map(\.absoluteString) + (board.strings ?? []) : []
        if let link = texts.lazy.compactMap({ Links.find($0) }).first { return .link(link) }
        // Refused: asking for the other forms would only ask the user once more.
        if hasText && texts.isEmpty { return .refused }
        let forms = board.types.filter { !isPage($0) } + board.types.filter(isPage)
        let copies = forms.flatMap { board.data(forPasteboardType: $0, inItemSet: nil) ?? [] }
        if let link = copies.lazy.compactMap({ Links.find(in: $0) }).first { return .link(link) }
        return .noLink
    }

    private static func isPage(_ form: String) -> Bool {
        UTType(form)?.conforms(to: .html) ?? false
    }

    /** The paste check on CI (.github/pastecheck) tries what happens when the button brings nothing. */
    private static var skipsButton: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["KULTRDL_PASTE_NOTHING"] != nil
        #else
        return false
        #endif
    }

    /** Collects what arrives, on whichever thread it does. */
    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private var links: [(at: Int, link: String)] = []
        private var readable = false
        private var failure: String?

        /** The link in the best form: addresses and text before the rest. */
        var link: String? { lock.withLock { links.min { $0.at < $1.at }?.link } }
        var isReadable: Bool { lock.withLock { readable } }
        var problem: String? { lock.withLock { failure } }

        func add(_ text: String?, at place: Int, _ problem: Error?) {
            note(text.flatMap { Links.find($0) }, any: text?.isEmpty == false, at: place, problem)
        }

        func add(_ data: Data?, at place: Int, _ problem: Error?) {
            note(data.flatMap { Links.find(in: $0) }, any: data?.isEmpty == false, at: place, problem)
        }

        private func note(_ link: String?, any: Bool, at place: Int, _ problem: Error?) {
            lock.withLock {
                if let link { links.append((place, link)) }
                if any { readable = true }
                if let problem { failure = "\((problem as NSError).domain) \((problem as NSError).code)" }
            }
        }
    }
}
