//
//  ReceiptReentrancyTests.swift
//  ProtectedPasteboardTests
//
//  Created by Artem Zabihailo on 02.01.2027.
//

import ProtectedPasteboard
import Testing

@MainActor
struct ReceiptReentrancyTests {
    @Test("Overlapping writes to a shared store leave no usable receipt", arguments: [false, true])
    func overlappingWrites(batchChanges: Bool) throws {
        let store = NotifyingStore()
        store.batchesChanges = batchChanges
        let board = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
        let previous = try board.write("previous", policy: .standard)
        var nested: ProtectedPasteboard.Receipt?
        store.afterReplace = {
            #expect(!board.clear(ifCurrent: previous))
            nested = try board.write("B", policy: .appPasteboard)
        }

        let outer = try board.write("A", policy: .standard)
        let inner = try #require(nested)
        #expect(!board.clear(ifCurrent: outer))
        #expect(!board.clear(ifCurrent: inner))
        #expect(store.metadataReadCount == 0)
        #expect(store.items == [.text("B")])

        let next = try board.write("C", policy: .standard)
        #expect(board.clear(ifCurrent: next))
        #expect(!board.clear(ifCurrent: next))
    }

    @Test("Reading the change count can invalidate the receipt being checked", arguments: [false, true])
    func writeDuringCountRead(batchChanges: Bool) throws {
        let store = NotifyingStore()
        store.batchesChanges = batchChanges
        let board = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
        let first = try board.write("A", policy: .standard)
        var second: Result<ProtectedPasteboard.Receipt, any Error>?
        store.onChangeCount = {
            second = Result { try board.write("B", policy: .standard) }
        }

        #expect(!board.clear(ifCurrent: first))
        #expect(store.items == [.text("B")])
        let current = try #require(second).get()
        #expect(board.clear(ifCurrent: current))
    }

    @Test("An explicit clear during a write invalidates the outer receipt")
    func nestedClear() throws {
        let store = NotifyingStore()
        store.batchesChanges = true
        let board = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
        store.afterReplace = { board.clear(location: .appPasteboard) }
        let receipt = try board.write("A", policy: .standard)
        #expect(store.items.isEmpty)
        #expect(!board.clear(ifCurrent: receipt))
    }

    @Test("A write from a removal callback survives stale cleanup")
    func writeDuringRemoval() throws {
        let store = NotifyingStore()
        store.batchesChanges = true
        let board = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
        let first = try board.write("A", policy: .standard)
        var nested: Result<ProtectedPasteboard.Receipt, any Error>?
        store.afterRemoval = {
            nested = Result { try board.write("B", policy: .standard) }
        }
        #expect(board.clear(ifCurrent: first))
        let inner = try #require(nested).get()
        #expect(!board.clear(ifCurrent: first))
        #expect(!board.clear(ifCurrent: inner))
        #expect(store.items == [.text("B")])
    }

    @Test("A failed replacement leaves the previous receipt usable")
    func failedReplacement() throws {
        let store = NotifyingStore()
        let board = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
        let previous = try board.write("previous", policy: .standard)
        store.beforeReplace = { throw StoreError.rejected }
        #expect(throws: StoreError.rejected) {
            try board.write("rejected", policy: .standard)
        }
        #expect(store.items == [.text("previous")])
        #expect(board.clear(ifCurrent: previous))
    }

    @Test("A failed outer write cannot restore a receipt over a successful nested write")
    func failedOuterWrite() throws {
        let store = NotifyingStore()
        store.batchesChanges = true
        let board = ProtectedPasteboard(systemStore: store, appPasteboardStore: store)
        let previous = try board.write("previous", policy: .standard)
        var nested: ProtectedPasteboard.Receipt?
        store.beforeReplace = {
            nested = try board.write("B", policy: .standard)
            throw StoreError.rejected
        }
        #expect(throws: StoreError.rejected) {
            try board.write("A", policy: .standard)
        }
        let inner = try #require(nested)
        #expect(!board.clear(ifCurrent: previous))
        #expect(!board.clear(ifCurrent: inner))
        #expect(store.items == [.text("B")])
    }

    @Test("Independent stores keep both receipts across a nested write")
    func independentStores() throws {
        let system = NotifyingStore()
        let board = ProtectedPasteboard(systemStore: system, appPasteboardStore: InMemoryPasteboardStore())
        var nested: ProtectedPasteboard.Receipt?
        system.afterReplace = { nested = try board.write("B", policy: .appPasteboard) }
        let outer = try board.write("A", policy: .standard)
        let inner = try #require(nested)
        #expect(board.clear(ifCurrent: outer))
        #expect(board.clear(ifCurrent: inner))
    }

    private enum StoreError: Error { case rejected }

    private final class NotifyingStore: InMemoryPasteboardStore {
        var beforeReplace: (() throws -> Void)?
        var afterReplace: (() throws -> Void)?
        var onChangeCount: (() -> Void)?
        var afterRemoval: (() -> Void)?

        override var changeCount: Int {
            let callback = onChangeCount
            onChangeCount = nil
            callback?()
            return super.changeCount
        }

        override func replaceItems(
            _ items: [PasteboardItem],
            options: PasteboardWriteOptions
        ) throws -> Int {
            let before = beforeReplace
            beforeReplace = nil
            try before?()
            let count = try super.replaceItems(items, options: options)
            let after = afterReplace
            afterReplace = nil
            try after?()
            return count
        }

        override func removeAllItems() -> Int {
            let count = super.removeAllItems()
            let callback = afterRemoval
            afterRemoval = nil
            callback?()
            return count
        }
    }
}
