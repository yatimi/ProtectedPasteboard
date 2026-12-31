//
//  PasteboardReadPolicyTests.swift
//  ProtectedPasteboardTests
//
//  Created by Artem Zabihailo on 31.12.2026.
//

import Foundation
import ProtectedPasteboard
import Testing
import UniformTypeIdentifiers

@MainActor
struct PasteboardReadPolicyTests {
    private let system = InMemoryPasteboardStore()
    private let application = InMemoryPasteboardStore()

    private var pasteboard: ProtectedPasteboard {
        ProtectedPasteboard(systemStore: system, appPasteboardStore: application)
    }

    @Test("Read limits must be positive", arguments: [0, -1])
    func invalidLimit(_ limit: Int) {
        #expect(throws: ProtectedPasteboard.Error.invalidMaximumByteCount) {
            try PasteboardReadPolicy(allowedTypes: .any, maximumByteCount: limit)
        }
    }

    @Test("Reads and writes reject empty type sets", arguments: [
        PasteboardReadPolicy.AllowedTypes.exact([]), .conforming(to: []),
    ])
    func emptyTypeSet(_ types: PasteboardReadPolicy.AllowedTypes) {
        let error = PasteboardPolicy.Configuration.ValidationError.emptyTypeSet
        #expect(throws: error) {
            try PasteboardReadPolicy(allowedTypes: types, maximumByteCount: 1)
        }
        #expect(throws: error) {
            try PasteboardPolicy.Configuration(
                destination: .appPasteboard,
                expiration: .whenReplaced,
                allowedTypes: types
            )
        }
    }

    @Test("Creation and denied requests leave both stores untouched")
    func deniedRequests() throws {
        system.simulateExternalWrite([.text("system")])
        application.simulateExternalWrite([.text("app")])
        let policy = try PasteboardReadPolicy(allowedTypes: .exact([.text]), maximumByteCount: 8)
        let reader = pasteboard.reader(policy: policy)
        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.utf8PlainText.identifier)) {
            try reader.readStringAfterUserAction()
        }
        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.png.identifier)) {
            try reader.readDataAfterUserAction(ofExactType: .png)
        }
        #expect(system.items == [.text("system")])
        #expect(application.items == [.text("app")])
        for store in [system, application] {
            #expect(store.metadataReadCount == 0)
            #expect(store.selectiveReadCount == 0)
            #expect(store.writeCount == 0)
        }
    }

    @Test("Conformance permits a request but never selects a sibling representation")
    func exactLookup() throws {
        let policy = try PasteboardReadPolicy(allowedTypes: .conforming(to: [.image]), maximumByteCount: 1)
        let reader = pasteboard.reader(policy: policy)
        system.simulateExternalWrite([.data(Data([1]), type: .jpeg)])
        #expect(try reader.readDataAfterUserAction(ofExactType: .png) == nil)
        system.simulateExternalWrite([
            .data(Data([1]), type: .jpeg),
            .data(Data([2]), type: .png),
            .data(Data([3]), type: .png),
        ])
        #expect(try reader.readDataAfterUserAction(ofExactType: .png) == Data([2]))
        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.url.identifier)) {
            try reader.readDataAfterUserAction(ofExactType: .url)
        }
        #expect(system.selectiveReadCount == 2)
    }

    @Test("App reads use current content and measure UTF-8 bytes before decoding")
    func scopedText() throws {
        let policy = try PasteboardReadPolicy(allowedTypes: .exact([.utf8PlainText]), maximumByteCount: 2)
        let reader = pasteboard.reader(policy: policy, from: .appPasteboard)
        #expect(try reader.readStringAfterUserAction() == nil)
        application.simulateExternalWrite([.text("")])
        #expect(try reader.readStringAfterUserAction() == "")
        application.simulateExternalWrite([.text("é")])
        #expect(try reader.readStringAfterUserAction() == "é")
        application.simulateExternalWrite([.text("€"), .text("a")])
        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 3, maximum: 2)) {
            try reader.readStringAfterUserAction()
        }
        application.simulateExternalWrite([.data(Data([0xff, 0xff, 0xff]), type: .utf8PlainText)])
        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 3, maximum: 2)) {
            try reader.readStringAfterUserAction()
        }
        application.simulateExternalWrite([.data(Data([0xff]), type: .utf8PlainText)])
        #expect(throws: ProtectedPasteboard.Error.invalidUTF8) {
            try reader.readStringAfterUserAction()
        }
        #expect(application.selectiveReadCount == 6)
        #expect(system.selectiveReadCount == 0)
    }

    @Test("Unrestricted types still enforce size, identity and store errors")
    func dataFailures() throws {
        enum Failure: Error { case unavailable }
        let policy = try PasteboardReadPolicy(allowedTypes: .any, maximumByteCount: 1)
        let reader = pasteboard.reader(policy: policy, from: .appPasteboard)
        application.readOverride = .init(type: .png, data: Data([1, 2]))
        #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 2, maximum: 1)) {
            try reader.readDataAfterUserAction(ofExactType: .png)
        }
        application.readOverride = .init(type: .jpeg, data: Data([1, 2]))
        #expect(throws: ProtectedPasteboard.ValidationError.unexpectedRepresentationType) {
            try reader.readDataAfterUserAction(ofExactType: .png)
        }
        application.readError = Failure.unavailable
        #expect(throws: Failure.unavailable) {
            try reader.readDataAfterUserAction(ofExactType: .png)
        }
        #expect(application.selectiveReadCount == 3)
    }

    @Test("Existing method references remain unambiguous and independent of readers")
    func originalAPI() throws {
        let facade = pasteboard
        let readText = facade.readStringAfterUserAction
        let readData = facade.readDataAfterUserAction
        let policy = try PasteboardReadPolicy(allowedTypes: .exact([.png]), maximumByteCount: 1)
        let reader = facade.reader(policy: policy)
        system.simulateExternalWrite([.text("ok")])
        #expect(throws: ProtectedPasteboard.Error.disallowedType(UTType.utf8PlainText.identifier)) {
            try reader.readStringAfterUserAction()
        }
        #expect(try readText(.system, 2) == "ok")
        #expect(try readData(.utf8PlainText, 2, .system) == Data("ok".utf8))
        #expect(try facade.readStringAfterUserAction() == "ok")
    }
}
