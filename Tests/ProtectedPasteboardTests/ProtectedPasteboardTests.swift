//
//  ProtectedPasteboardTests.swift
//  ProtectedPasteboardTests
//
//  Created by Tommy on 04.08.2026.
//

import Foundation
import Testing
import UniformTypeIdentifiers
@testable import ProtectedPasteboard

@MainActor
struct ProtectedPasteboardTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Sensitive writes disable Universal Clipboard and expire")
    func sensitiveWriteResolvesSecureOptions() throws {
        let system = InMemoryPasteboardStore()
        let application = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system, application: application)

        let receipt = try pasteboard.write("DE89 3704 0044 0532 0130 00", policy: .sensitive)

        #expect(system.items == [.text("DE89 3704 0044 0532 0130 00")])
        #expect(system.lastOptions?.localOnly == true)
        #expect(system.lastOptions?.expirationDate == now.addingTimeInterval(60))
        #expect(receipt.location == .system)
        #expect(receipt.expirationDate == now.addingTimeInterval(60))
        #expect(application.items.isEmpty)
    }

    @Test("One-time codes use a local-only system write for exactly 30 seconds")
    func oneTimeCodeLifetime() throws {
        let system = InMemoryPasteboardStore()
        let application = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system, application: application)
        let receipt = try pasteboard.write("481920", policy: .oneTimeCode)
        let deadline = now.addingTimeInterval(30)

        #expect(receipt.location == .system)
        #expect(system.lastOptions?.localOnly == true)
        #expect(system.lastOptions?.expirationDate == deadline)
        #expect(application.writeCount == 0)
        #expect(receipt.expirationDate == deadline)
        #expect(!receipt.isExpired(at: deadline.addingTimeInterval(-0.001)))
        #expect(receipt.isExpired(at: deadline))
    }

    @Test("One-time codes allow up to 1024 UTF-8 bytes and reject extra representations")
    func oneTimeCodeLimits() throws {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let text = String(repeating: "é", count: 512)
        try pasteboard.write(text, policy: .oneTimeCode)

        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 1_025, maximum: 1_024)) {
            try pasteboard.write(text + "x", policy: .oneTimeCode)
        }
        let url = try #require(URL(string: "https://example.com/"))
        let item = PasteboardItem.url(url)
        #expect(item.byteCount == 2 * url.absoluteString.utf8.count)
        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.url.identifier)) {
            try pasteboard.write(item, policy: .oneTimeCode)
        }
        #expect(system.writeCount == 1)
        #expect(system.items == [.text(text)])
    }

    @Test("App pasteboard writes never touch the system store")
    func appPasteboardRoutesToAppStore() throws {
        let system = InMemoryPasteboardStore()
        let application = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system, application: application)

        let receipt = try pasteboard.write("internal value", policy: .appPasteboard)

        #expect(system.items.isEmpty)
        #expect(application.items == [.text("internal value")])
        #expect(application.lastOptions?.localOnly == true)
        #expect(receipt.location == .appPasteboard)
        #expect(!receipt.isExpired(at: .distantFuture))
    }

    @Test("Prohibition precedes item validation, clock access and storage")
    func prohibitedPolicyRejectsWrite() {
        let system = InMemoryPasteboardStore()
        let application = InMemoryPasteboardStore()
        let pasteboard = ProtectedPasteboard(systemStore: system, appPasteboardStore: application) {
            Issue.record("A prohibited write must not read the clock")
            return now
        }
        let reason = "Copying is disabled."
        let policy = PasteboardPolicy.prohibited(reason: reason)
        let denied = ProtectedPasteboard.Error.prohibited(reason: reason)

        #expect(throws: denied) { try pasteboard.write("test", policy: policy) }
        #expect(throws: denied) { try pasteboard.write(.text("test"), policy: policy) }
        #expect(throws: denied) { try pasteboard.write([], policy: policy) }
        #expect(system.writeCount == 0)
        #expect(application.writeCount == 0)
    }

    @Test("Policy rejects oversized payloads")
    func payloadLimitIsEnforced() throws {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let policy = try PasteboardPolicy(
            destination: .system(universalClipboard: .disabled),
            expiration: .after(seconds: 10),
            maximumPayloadSize: 3
        )

        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 4, maximum: 3)) {
            try pasteboard.write("1234", policy: policy)
        }
        #expect(system.writeCount == 0)
    }

    @Test("Policy rejects representations outside its allowlist")
    func typeAllowlistIsEnforced() {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let item = PasteboardItem.data(Data([0xCA, 0xFE]), type: .png)

        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.png.identifier)) {
            try pasteboard.write(item, policy: .sensitive)
        }
        #expect(system.writeCount == 0)
    }

    @Test("Text reads decode UTF-8 without loading all items")
    func userInitiatedReadReturnsText() throws {
        let system = InMemoryPasteboardStore(items: [.text("hello")])
        let pasteboard = makePasteboard(system: system)

        let value = try pasteboard.readStringAfterUserAction()

        #expect(value == "hello")
        #expect(system.selectiveReadCount == 1)
    }

    @Test("The default text read accepts 64 KiB and never skips an oversized first match")
    func defaultTextReadLimit() throws {
        let text = String(repeating: "é", count: 32_768)
        let system = InMemoryPasteboardStore(items: [.text(text)])
        let pasteboard = makePasteboard(system: system)
        let accepted = try pasteboard.readStringAfterUserAction()
        #expect(accepted == text)

        system.simulateExternalWrite([.text(text + "x"), .text("ok")])
        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 65_537, maximum: 65_536)) {
            try pasteboard.readStringAfterUserAction()
        }
    }

    @Test("Text reads select exact UTF-8 representation deterministically")
    func textReadDoesNotDecodeHTMLAsPlainText() throws {
        let item = try PasteboardItem(representations: [
            .init(type: .html, data: Data("<b>wrong</b>".utf8)),
            .init(type: .utf8PlainText, data: Data("correct".utf8)),
        ])
        let system = InMemoryPasteboardStore(items: [item])
        let pasteboard = makePasteboard(system: system)

        let value = try pasteboard.readStringAfterUserAction()

        #expect(value == "correct")
    }

    @Test("Data reads request only the exact representation")
    func dataReadSelectsExactType() throws {
        let expected = Data([0xCA, 0xFE])
        let item = try PasteboardItem(representations: [
            .init(type: .html, data: Data("<b>ignored</b>".utf8)),
            .init(type: .png, data: expected),
        ])
        let system = InMemoryPasteboardStore(items: [item])
        let pasteboard = makePasteboard(system: system)

        let value = try pasteboard.readDataAfterUserAction(
            ofExactType: .png,
            maximumByteCount: 2
        )

        #expect(value == expected)
        #expect(system.selectiveReadCount == 1)
    }

    @Test("Data reads reject oversized representations")
    func dataReadEnforcesSizeLimit() {
        let system = InMemoryPasteboardStore(items: [
            .data(Data([0xCA, 0xFE]), type: .png),
        ])
        let pasteboard = makePasteboard(system: system)

        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 2, maximum: 1)) {
            try pasteboard.readDataAfterUserAction(
                ofExactType: .png,
                maximumByteCount: 1
            )
        }
    }

    @Test("Receipt clearing preserves content copied later")
    func staleReceiptDoesNotClearNewContent() throws {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let receipt = try pasteboard.write("first", policy: .sensitive)
        system.simulateExternalWrite([.text("new user content")])

        let didClear = pasteboard.clear(ifCurrent: receipt)

        #expect(didClear == false)
        #expect(system.items == [.text("new user content")])
    }

    @Test("Receipt clears the exact write it represents")
    func currentReceiptClearsContent() throws {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let receipt = try pasteboard.write("temporary", policy: .sensitive)

        let didClear = pasteboard.clear(ifCurrent: receipt)

        #expect(didClear)
        #expect(system.items.isEmpty)
    }

    @Test("Snapshot inspection does not decode payloads")
    func inspectionUsesMetadataOnly() throws {
        let url = try #require(URL(string: "https://example.com"))
        let system = InMemoryPasteboardStore(items: [.url(url)])
        let pasteboard = makePasteboard(system: system)

        let snapshot = pasteboard.inspect()

        #expect(snapshot.items.count == 1)
        #expect(snapshot.items.first?.types == [.url, .utf8PlainText])
        #expect(system.selectiveReadCount == 0)
    }

    @Test("Content checks inspect metadata without reading payloads")
    func contentCheckUsesMetadataOnly() throws {
        let url = try #require(URL(string: "https://example.com"))
        let system = InMemoryPasteboardStore(items: [.url(url)])
        let pasteboard = makePasteboard(system: system)

        let containsText = pasteboard.advertisesContent(conformingTo: .text)
        let containsImage = pasteboard.advertisesContent(conformingTo: .image)

        #expect(containsText)
        #expect(containsImage == false)
        #expect(system.selectiveReadCount == 0)
    }

    @Test("Receipt cannot clear through another facade")
    func receiptIsBoundToItsFacade() throws {
        let system = InMemoryPasteboardStore()
        let application = InMemoryPasteboardStore()
        let writer = makePasteboard(system: system, application: application)
        let otherFacade = makePasteboard(system: system, application: application)
        let receipt = try writer.write("temporary", policy: .sensitive)

        let didClear = otherFacade.clear(ifCurrent: receipt)

        #expect(didClear == false)
        #expect(system.items == [.text("temporary")])
    }

    @Test("Invalid policy settings are rejected")
    func invalidConfigurationIsRejected() {
        #expect(throws: PasteboardPolicy.Configuration.ValidationError.nonPositiveExpiration) {
            try PasteboardPolicy(
                destination: .system(universalClipboard: .disabled),
                expiration: .after(seconds: 0)
            )
        }

        #expect(throws: PasteboardPolicy.Configuration.ValidationError.nonFiniteExpiration) {
            try PasteboardPolicy(
                destination: .system(universalClipboard: .disabled),
                expiration: .at(Date(timeIntervalSinceReferenceDate: .infinity))
            )
        }

        #expect(throws: PasteboardPolicy.Configuration.ValidationError.nonPositivePayloadLimit) {
            try PasteboardPolicy(
                destination: .appPasteboard,
                expiration: .whenReplaced,
                maximumPayloadSize: -1
            )
        }
    }

    @Test("An elapsed deadline leaves the previous write intact", arguments: [-15.0, 0.0])
    func elapsedDeadline(_ offset: TimeInterval) throws {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let receipt = try pasteboard.write("keep", policy: .standard)
        let policy = try PasteboardPolicy(
            destination: .system(universalClipboard: .disabled),
            expiration: .at(now.addingTimeInterval(offset))
        )

        #expect(throws: ProtectedPasteboard.ValidationError.invalidExpirationDate) {
            try pasteboard.write("expired", policy: policy)
        }
        #expect(system.writeCount == 1)
        #expect(system.items == [.text("keep")])
        #expect(pasteboard.clear(ifCurrent: receipt))
    }

    @Test("Expiration is checked after resolving a relative interval")
    func roundedExpiration() throws {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let policy = try PasteboardPolicy(
            destination: .system(universalClipboard: .disabled),
            expiration: .after(seconds: .leastNonzeroMagnitude)
        )
        #expect(throws: ProtectedPasteboard.ValidationError.invalidExpirationDate) {
            try pasteboard.write("test", policy: policy)
        }
        #expect(system.writeCount == 0)
    }

    @Test("Size errors include every item and representation")
    func fullPayloadSize() throws {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        let policy = try PasteboardPolicy(
            destination: .system(universalClipboard: .disabled),
            expiration: .whenReplaced,
            maximumPayloadSize: 3
        )
        let item = try PasteboardItem(representations: [
            .init(type: .utf8PlainText, data: Data("ab".utf8)),
            .init(type: .html, data: Data("cd".utf8)),
        ])
        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 14, maximum: 3)) {
            try pasteboard.write([item, .text("1234567890")], policy: policy)
        }
        #expect(system.writeCount == 0)
        try pasteboard.write("€", policy: policy)
        #expect(system.writeCount == 1)
    }

    @Test("Batched counts do not let an older receipt clear a newer write")
    func batchedCounts() throws {
        let system = InMemoryPasteboardStore()
        system.batchesChanges = true
        let pasteboard = makePasteboard(system: system)
        let first = try pasteboard.write("first", policy: .standard)
        let second = try pasteboard.write("second", policy: .standard)
        let app = try pasteboard.write("internal", policy: .appPasteboard)

        #expect(first != second)
        #expect(!pasteboard.clear(ifCurrent: first))
        #expect(system.items == [.text("second")])
        #expect(pasteboard.clear(ifCurrent: second))
        #expect(!pasteboard.clear(ifCurrent: second))
        #expect(pasteboard.clear(ifCurrent: app))

        let third = try pasteboard.write("third", policy: .standard)
        pasteboard.clear(location: .system)
        #expect(!pasteboard.clear(ifCurrent: third))
    }

    @Test("Destinations sharing a store also share its current write ID")
    func sharedStoreReceipts() throws {
        let store = InMemoryPasteboardStore()
        store.batchesChanges = true
        let pasteboard = makePasteboard(system: store, application: store)
        let first = try pasteboard.write("first", policy: .standard)
        let second = try pasteboard.write("second", policy: .appPasteboard)

        #expect(!pasteboard.clear(ifCurrent: first))
        #expect(store.items == [.text("second")])
        pasteboard.clear(location: .system)
        #expect(!pasteboard.clear(ifCurrent: second))
    }

    @Test("A mismatched store representation is rejected before decoding")
    func mismatchedRepresentation() {
        let system = InMemoryPasteboardStore()
        system.readOverride = .init(type: .html, data: Data("wrong".utf8))
        let pasteboard = makePasteboard(system: system)
        #expect(throws: ProtectedPasteboard.ValidationError.unexpectedRepresentationType) {
            try pasteboard.readStringAfterUserAction()
        }
    }

    @Test("Invalid read limits do not trigger payload reads", arguments: [0, -1])
    func invalidReadLimit(_ limit: Int) {
        let system = InMemoryPasteboardStore()
        let pasteboard = makePasteboard(system: system)
        #expect(throws: ProtectedPasteboard.Error.invalidMaximumByteCount) {
            try pasteboard.readStringAfterUserAction(maximumByteCount: limit)
        }
        #expect(system.selectiveReadCount == 0)
    }

    @Test("Invalid UTF-8 is rejected without substitution")
    func malformedText() {
        let system = InMemoryPasteboardStore(items: [.data(Data([0xFF]), type: .utf8PlainText)])
        let pasteboard = makePasteboard(system: system)
        #expect(throws: ProtectedPasteboard.Error.invalidUTF8) {
            try pasteboard.readStringAfterUserAction()
        }
    }

    @Test("Items reject missing and duplicate representations")
    func invalidItems() {
        #expect(throws: PasteboardItem.ValidationError.emptyRepresentations) {
            try PasteboardItem(representations: [])
        }
        let value = PasteboardItem.Representation(type: .utf8PlainText, data: Data())
        #expect(throws: PasteboardItem.ValidationError.duplicateType(value.type.identifier)) {
            try PasteboardItem(representations: [value, value])
        }
        let pasteboard = makePasteboard()
        #expect(throws: ProtectedPasteboard.Error.emptyWrite) {
            try pasteboard.write([], policy: .standard)
        }
    }

    private func makePasteboard(
        system: InMemoryPasteboardStore = InMemoryPasteboardStore(),
        application: InMemoryPasteboardStore = InMemoryPasteboardStore()
    ) -> ProtectedPasteboard {
        ProtectedPasteboard(
            systemStore: system,
            appPasteboardStore: application,
            now: { now }
        )
    }
}
