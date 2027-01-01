//
//  UIKitPasteboardStoreTests.swift
//  ProtectedPasteboardTests
//
//  Created by Artem Zabihailo on 28.12.2026.
//

#if canImport(UIKit)
import Testing
import UIKit
import UniformTypeIdentifiers
import ProtectedPasteboard

@MainActor
struct UIKitPasteboardStoreTests {
    @Test("Single-item reads count items before matching and use fresh pasteboard state")
    func singleItemSelection() throws {
        try withPasteboard { board, store in
            let pasteboard = ProtectedPasteboard(systemStore: InMemoryPasteboardStore(), appPasteboardStore: store)
            let policy = try PasteboardReadPolicy(allowedTypes: .exact([.utf8PlainText]), maximumByteCount: 2)
            let reader = pasteboard.reader(policy: policy.requiringSingleItem(), from: .appPasteboard)
            let key = UTType.utf8PlainText.identifier
            let text = [key: Data("OK".utf8), UTType.html.identifier: Data("<b>other</b>".utf8)]
            #expect(try reader.readStringAfterUserAction() == nil)
            board.items = [text]
            #expect(try reader.readStringAfterUserAction() == "OK")
            #expect(store.snapshot().items.count == 1)

            board.items = [["com.example.binary": Data([1])], text]
            #expect(throws: PasteboardReadPolicy.ItemSelectionError.multipleItems) {
                try reader.readStringAfterUserAction()
            }
            #expect(try pasteboard.readStringAfterUserAction(from: .appPasteboard) == "OK")
            board.items = [[key: Data("hi".utf8)]]
            #expect(try reader.readStringAfterUserAction() == "hi")
        }
    }

    @Test("A scoped reader enforces the byte limit on UIKit text")
    func scopedReader() throws {
        try withPasteboard { board, store in
            let pasteboard = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
            let policy = try PasteboardReadPolicy(allowedTypes: .conforming(to: [.text]), maximumByteCount: 2)
            let reader = pasteboard.reader(policy: policy)
            let key = UTType.utf8PlainText.identifier
            board.items = [
                [key: Data("OK".utf8), UTType.html.identifier: Data("<b>other</b>".utf8)],
                [key: Data("NO".utf8)],
            ]
            #expect(board.types(forItemSet: nil)?.first?.contains(UTType.html.identifier) == true)
            #expect(try reader.readStringAfterUserAction() == "OK")

            board.setData(Data("abc".utf8), forPasteboardType: UTType.utf8PlainText.identifier)
            #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 3, maximum: 2)) {
                try reader.readStringAfterUserAction()
            }
        }
    }

    @Test("Exact reads reject compatible parent types", arguments: [UTType.plainText, .text, .data])
    func exactReadsRejectParentTypes(_ type: UTType) throws {
        try withPasteboard { board, store in
            board.setData(Data("test".utf8), forPasteboardType: UTType.utf8PlainText.identifier)
            let types = try #require(board.types(forItemSet: nil)?.first)
            #expect(types.contains(UTType.utf8PlainText.identifier))
            #expect(!types.contains(type.identifier))
            #expect(try store.readFirstRepresentation(ofExactType: type) == nil)
            #expect(try store.readRepresentationFromSingleItem(ofExactType: type) == nil)
        }
    }

    @Test("Reads select the first exact match across multiple items")
    func firstExactMatch() throws {
        try withPasteboard { board, store in
            let key = UTType.utf8PlainText.identifier
            board.items = [
                ["com.example.binary": Data([0xFF])],
                [key: Data("first".utf8)],
                [key: Data("second".utf8)],
            ]
            let value = try store.readFirstRepresentation(ofExactType: .utf8PlainText)
            #expect(value?.data == Data("first".utf8))
            #expect(try store.readFirstRepresentation(ofExactType: .png) == nil)
        }
    }

    @Test("URLs round-trip through UIKit and retain plain text")
    func urlRepresentations() throws {
        try withPasteboard { board, store in
            let url = try #require(URL(string: "https://example.com/a%20b?x=1#test"))
            let options = PasteboardWriteOptions(localOnly: true, expirationDate: nil)
            try store.replaceItems([.url(url)], options: options)
            #expect(board.url == url)
            #expect(board.string == url.absoluteString)
            #expect(try store.readFirstRepresentation(ofExactType: .url)?.data == Data(url.absoluteString.utf8))
            let policy = try PasteboardReadPolicy(allowedTypes: .exact([.url]), maximumByteCount: 128)
            let pasteboard = ProtectedPasteboard(systemStore: store, appPasteboardStore: InMemoryPasteboardStore())
            let reader = pasteboard.reader(policy: policy.requiringSingleItem())
            #expect(try reader.readDataAfterUserAction(ofExactType: .url) == Data(url.absoluteString.utf8))
        }
    }

    @Test("An invalid URL rejects the entire write without replacing content")
    func invalidURL() {
        withPasteboard { board, store in
            board.string = "keep"
            let options = PasteboardWriteOptions(localOnly: true, expirationDate: nil)
            #expect(throws: ProtectedPasteboard.ValidationError.invalidURL) {
                try store.replaceItems([.text("new"), .data(Data([0xFF]), type: .url)], options: options)
            }
            #expect(board.string == "keep")
        }
    }

    @Test("Snapshots reflect writes and clearing")
    func snapshotInvalidation() throws {
        try withPasteboard { _, store in
            let options = PasteboardWriteOptions(localOnly: true, expirationDate: nil)
            try store.replaceItems([.text("test")], options: options)
            #expect(store.snapshot().items.first?.types.contains(.utf8PlainText) == true)
            store.removeAllItems()
            #expect(store.snapshot().items.isEmpty)
            #expect(try store.readFirstRepresentation(ofExactType: .utf8PlainText) == nil)
        }
    }

    @Test("A stale receipt preserves a later UIKit write")
    func consecutiveWrites() throws {
        try withPasteboard { board, store in
            let facade = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
            let first = try facade.write("first", policy: .sensitive)
            let second = try facade.write("second", policy: .sensitive)
            #expect(!facade.clear(ifCurrent: first))
            #expect(board.string == "second")
            #expect(facade.clear(ifCurrent: second))
            #expect(board.numberOfItems == 0)
        }
    }

    @Test("An elapsed deadline preserves the existing UIKit payload")
    func expiredWritePreservesContent() throws {
        try withPasteboard { board, store in
            let facade = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
            board.string = "keep"
            let policy = try PasteboardPolicy(destination: .appPasteboard, expiration: .at(.distantPast))
            #expect(throws: ProtectedPasteboard.ValidationError.invalidExpirationDate) {
                try facade.write("expired", policy: policy)
            }
            #expect(board.string == "keep")
        }
    }

    @Test("A delayed cleanup preserves an external UIKit replacement")
    func delayedCleanup() async throws {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let store = UIKitPasteboardStore(pasteboard: board)
        let facade = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
        let receipt = try facade.write("old", policy: .sensitive)
        let previous = store.snapshot()
        let replacement = try #require(URL(string: "https://example.com"))
        board.url = replacement

        // UIKit can publish a batched change count at the end of the event loop.
        for _ in 0..<100 {
            if board.changeCount != previous.changeCount { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try #require(board.changeCount != previous.changeCount)
        #expect(store.snapshot().items.first?.types.contains(.url) == true)
        #expect(!facade.clear(ifCurrent: receipt))
        #expect(board.url == replacement)
    }

    private func withPasteboard(_ body: (UIPasteboard, UIKitPasteboardStore) throws -> Void) rethrows {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        try body(board, UIKitPasteboardStore(pasteboard: board))
    }
}
#endif
