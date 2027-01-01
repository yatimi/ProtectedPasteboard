//
//  SingleItemReadingTests.swift
//  ProtectedPasteboardTests
//
//  Created by Artem Zabihailo on 31.12.2026.
//

import Foundation
import Testing
import UniformTypeIdentifiers
@testable import ProtectedPasteboard

@MainActor
struct SingleItemReadingTests {
    private typealias SelectionError = PasteboardReadPolicy.ItemSelectionError

    private let store = SingleItemStore()
    private let legacy = InMemoryPasteboardStore(items: [.text("legacy")])

    private var pasteboard: ProtectedPasteboard {
        ProtectedPasteboard(systemStore: store, appPasteboardStore: legacy)
    }

    @Test("Requiring a single item preserves the original policy and initializer")
    func policyCopy() throws {
        let makePolicy = PasteboardReadPolicy.init
        let base = try makePolicy(.exact([.utf8PlainText]), 512)
        let strict = base.requiringSingleItem()

        #expect(base.requiresSingleItem == false)
        #expect(strict.requiresSingleItem)
        #expect(strict != base)
        #expect(strict.allowedTypes == base.allowedTypes)
        #expect(strict.maximumByteCount == base.maximumByteCount)
        #expect(strict.requiringSingleItem() == strict)
    }

    @Test("A legacy store remains usable but cannot silently accept a strict read")
    func unsupportedStore() throws {
        let base = try PasteboardReadPolicy(allowedTypes: .exact([.utf8PlainText]), maximumByteCount: 6)
        let reader = pasteboard.reader(policy: base.requiringSingleItem(), from: .appPasteboard)
        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.png.identifier)) {
            try reader.readDataAfterUserAction(ofExactType: .png)
        }
        #expect(throws: SelectionError.unsupportedByStore) {
            try reader.readStringAfterUserAction()
        }
        #expect(legacy.metadataReadCount == 0)
        #expect(legacy.selectiveReadCount == 0)
        #expect(store.metadataReadCount == 0)
        #expect(store.selectiveReadCount == 0)
        #expect(try pasteboard.reader(policy: base, from: .appPasteboard).readStringAfterUserAction() == "legacy")
    }

    @Test("Disallowed requests fail before single-item inspection")
    func deniedType() throws {
        store.simulateExternalWrite([.text("a"), .text("b")])
        let policy = try PasteboardReadPolicy(allowedTypes: .exact([.text]), maximumByteCount: 8)
        let reader = pasteboard.reader(policy: policy.requiringSingleItem())
        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.utf8PlainText.identifier)) {
            try reader.readStringAfterUserAction()
        }
        #expect(store.metadataReadCount == 0)
        #expect(store.typeCheckCount == 0)
        #expect(store.selectiveReadCount == 0)
    }

    @Test("All items count before filtering or loading", arguments: [
        [PasteboardItem.text("same"), .text("same")],
        [.data(Data(), type: .png), .text("a")],
        [.text("a"), .data(Data(), type: .png)],
        [.data(Data(), type: .png), .data(Data(), type: .jpeg)],
        [.text("too large"), .text("a")],
    ])
    func rejectsMultipleItems(_ items: [PasteboardItem]) throws {
        store.simulateExternalWrite(items)
        let policy = try PasteboardReadPolicy(allowedTypes: .exact([.utf8PlainText]), maximumByteCount: 1)
        let reader = pasteboard.reader(policy: policy.requiringSingleItem())
        #expect(throws: SelectionError.multipleItems) {
            try reader.readStringAfterUserAction()
        }
        #expect(store.typeCheckCount == 0)
        #expect(store.selectiveReadCount == 0)
        #expect(store.items == items)
    }

    @Test("Empty sources and unavailable exact types do not load bytes")
    func missingRepresentation() throws {
        let policy = try PasteboardReadPolicy(allowedTypes: .conforming(to: [.image]), maximumByteCount: 1)
        let reader = pasteboard.reader(policy: policy.requiringSingleItem())
        #expect(try reader.readDataAfterUserAction(ofExactType: .png) == nil)
        #expect(store.typeCheckCount == 0)
        store.simulateExternalWrite([.data(Data([1]), type: .jpeg)])
        #expect(try reader.readDataAfterUserAction(ofExactType: .png) == nil)
        #expect(store.selectiveReadCount == 0)
        store.simulateExternalWrite([.data(Data([2]), type: .png)])
        #expect(try reader.readDataAfterUserAction(ofExactType: .png) == Data([2]))
        #expect(store.selectiveReadCount == 1)
    }

    @Test("Strict reads validate only the selected representation and preserve text")
    func multipleRepresentations() throws {
        let policy = try PasteboardReadPolicy(allowedTypes: .exact([.utf8PlainText]), maximumByteCount: 4)
        let reader = pasteboard.reader(policy: policy.requiringSingleItem())
        let item = try PasteboardItem(representations: [
            .init(type: .html, data: Data("<b>other</b>".utf8)),
            .init(type: .utf8PlainText, data: Data("é\na".utf8)),
        ])
        store.simulateExternalWrite([item])
        #expect(try reader.readStringAfterUserAction() == "é\na")
        store.simulateExternalWrite([.text("")])
        #expect(try reader.readStringAfterUserAction() == "")
        #expect(store.selectiveReadCount == 2)
    }

    @Test("Strict reads preserve store errors and check type and size before decoding")
    func readFailures() throws {
        enum Failure: Error { case unavailable }
        let policy = try PasteboardReadPolicy(allowedTypes: .any, maximumByteCount: 1)
        let reader = pasteboard.reader(policy: policy.requiringSingleItem())
        store.simulateExternalWrite([.text("a")])
        store.readOverride = .init(type: .png, data: Data([0xff, 0xff]))
        #expect(throws: ProtectedPasteboard.ValidationError.unexpectedRepresentationType) {
            try reader.readStringAfterUserAction()
        }
        store.readOverride = .init(type: .utf8PlainText, data: Data([0xff, 0xff]))
        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 2, maximum: 1)) {
            try reader.readStringAfterUserAction()
        }
        store.readOverride = .init(type: .utf8PlainText, data: Data([0xff]))
        #expect(throws: ProtectedPasteboard.Error.invalidUTF8) {
            try reader.readStringAfterUserAction()
        }
        store.readError = Failure.unavailable
        #expect(throws: Failure.unavailable) {
            try reader.readStringAfterUserAction()
        }
        #expect(store.selectiveReadCount == 4)
    }

    @Test(
        "A changed revision or item count during type inspection stops loading",
        arguments: [true, false], [true, false]
    )
    func changedWhileMatching(revisionChanges: Bool, matches: Bool) {
        store.simulateExternalWrite([.text("a")])
        var count = store.items.count
        #expect(throws: SelectionError.sourceChanged) {
            try store.readStableSingleItem(
                numberOfItems: { count },
                hasExactType: {
                    if revisionChanges {
                        store.simulateExternalWrite([.text("b")])
                    } else {
                        count = 2
                    }
                    return matches
                },
                load: {
                    Issue.record("Loaded data after the source changed")
                    return nil
                }
            )
        }
    }

    @Test(
        "Changes during loading discard both data and an unavailable result",
        arguments: [true, false], [true, false]
    )
    func changedWhileLoading(revisionChanges: Bool, returnsData: Bool) {
        store.simulateExternalWrite([.text("a")])
        store.batchesChanges = !revisionChanges
        var loads = 0
        #expect(throws: SelectionError.sourceChanged) {
            try store.readStableSingleItem(
                numberOfItems: { store.items.count },
                hasExactType: { true },
                load: {
                    loads += 1
                    _ = try store.replaceItems(
                        revisionChanges ? [.text("b")] : [],
                        options: PasteboardWriteOptions(localOnly: true, expirationDate: nil)
                    )
                    return returnsData ? .init(type: .utf8PlainText, data: Data([65])) : nil
                }
            )
        }
        #expect(loads == 1)
    }
}

@MainActor
private final class SingleItemStore: InMemoryPasteboardStore, SingleItemPasteboardReading {
    private(set) var typeCheckCount = 0

    func readRepresentationFromSingleItem(
        ofExactType type: UTType
    ) throws -> PasteboardItem.Representation? {
        try readStableSingleItem(
            numberOfItems: { items.count },
            hasExactType: {
                typeCheckCount += 1
                return items.first?.representations.contains { $0.type == type } == true
            },
            load: { try readFirstRepresentation(ofExactType: type) }
        )
    }
}
