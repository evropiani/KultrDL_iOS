import Foundation
import KultrDLCore
import UIKit
import UniformTypeIdentifiers

/**
 * The link in what the Paste button hands over. Apps copy links in
 * different ways: as a web address, as text, as both, or inside a sentence.
 * Asking for text alone (as KultrDL did up to 1.6.0) finds nothing in a
 * copied address, so every form that was copied is looked through.
 */
enum Pasted {
    static let types: [UTType] = [.url, .utf8PlainText, .utf16PlainText, .plainText, .text, .html]

    @MainActor
    static func link(_ items: [NSItemProvider]) async -> String? {
        for item in items {
            if let url = await url(item), let link = Links.find(url.absoluteString) { return link }
            if let text = await text(item), let link = Links.find(text) { return link }
        }
        // Whatever else was copied along: the bytes themselves, plain forms before web pages.
        for item in items {
            let forms = item.registeredTypeIdentifiers
            for form in forms.filter({ !isPage($0) }) + forms.filter(isPage) {
                if let data = await data(item, form), let link = Links.find(in: data) { return link }
            }
        }
        // Nothing handed over at all: ask the clipboard itself (iOS may ask for permission then).
        guard items.isEmpty else { return nil }
        let board = UIPasteboard.general
        return (board.url?.absoluteString).flatMap(Links.find) ?? board.string.flatMap(Links.find)
    }

    private static func isPage(_ form: String) -> Bool {
        UTType(form)?.conforms(to: .html) ?? false
    }

    private static func url(_ item: NSItemProvider) async -> URL? {
        guard item.canLoadObject(ofClass: URL.self) else { return nil }
        return await withCheckedContinuation { done in
            _ = item.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
        }
    }

    private static func text(_ item: NSItemProvider) async -> String? {
        guard item.canLoadObject(ofClass: String.self) else { return nil }
        return await withCheckedContinuation { done in
            _ = item.loadObject(ofClass: String.self) { text, _ in done.resume(returning: text) }
        }
    }

    private static func data(_ item: NSItemProvider, _ form: String) async -> Data? {
        await withCheckedContinuation { done in
            _ = item.loadDataRepresentation(forTypeIdentifier: form) { data, _ in done.resume(returning: data) }
        }
    }
}
