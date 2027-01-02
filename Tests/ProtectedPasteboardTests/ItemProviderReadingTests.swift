//
//  ItemProviderReadingTests.swift
//  ProtectedPasteboardTests
//
//  Created by Tommy on 01.01.2027.
//

import Foundation
import Testing
import UniformTypeIdentifiers
import ProtectedPasteboard
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct ItemProviderReadingTests {
    private let policy: PasteboardReadPolicy
    private let utf8 = UTType.utf8PlainText.identifier

    init() throws {
        policy = try PasteboardReadPolicy(allowedTypes: .exact([.utf8PlainText]), maximumByteCount: 4)
    }

    #if canImport(UIKit)
    @available(iOS 16, *)
    @Test("A paste control target forwards the complete provider array")
    func pasteControl() async throws {
        let target = PasteTarget(policy: policy.requiringSingleItem())
        let control = UIPasteControl(configuration: .init())
        control.target = target
        let text = NSItemProvider(object: "OK" as NSString)

        control.target?.paste?(itemProviders: [NSItemProvider(), text])
        let multiple = try #require(target.read)
        await #expect(throws: PasteboardReadPolicy.ItemSelectionError.multipleItems) {
            try await waitForResult(of: multiple)
        }

        control.target?.paste?(itemProviders: [text])
        let single = try #require(target.read)
        let value = try await waitForResult(of: single)
        #expect(value == "OK")
    }
    #endif

    @Test("Denied requests fail before counting providers or checking registrations")
    func deniedRequest() async throws {
        let denied = try PasteboardReadPolicy(allowedTypes: .exact([.plainText]), maximumByteCount: 4)
            .requiringSingleItem()
        let provider = RecordingProvider()
        for providers in [[], [provider, provider]] {
            await #expect(throws: ProtectedPasteboard.Error.disallowedType(utf8)) {
                try await ProtectedPasteboard.readString(from: providers, policy: denied)
            }
        }
        #expect(provider.inspections == 0)
        #expect(provider.requests.isEmpty)
    }

    @Test("A strict policy counts all supplied entries before inspecting any provider")
    func multipleProviders() async {
        let text = RecordingProvider()
        let image = RecordingProvider()
        image.types = [.png]
        for providers in [[text, image], [image, text], [text, text]] {
            await #expect(throws: PasteboardReadPolicy.ItemSelectionError.multipleItems) {
                try await ProtectedPasteboard.readString(from: providers, policy: policy.requiringSingleItem())
            }
        }
        #expect(text.inspections == 0)
        #expect(image.inspections == 0)
        #expect(text.requests.isEmpty)
        #expect(image.requests.isEmpty)
    }

    @Test("Conformance permits the request but only an exact registration can supply text")
    func exactRegistration() async throws {
        let allowed = try PasteboardReadPolicy(allowedTypes: .conforming(to: [.text]), maximumByteCount: 4)
        let other = RecordingProvider()
        other.types = [.plainText, .text, .html]
        let selected = RecordingProvider()
        selected.types = [.html, .utf8PlainText]
        let later = RecordingProvider()

        let empty = try await ProtectedPasteboard.readString(from: [], policy: allowed.requiringSingleItem())
        let missing = try await ProtectedPasteboard.readString(from: [other], policy: allowed)
        let value = try await ProtectedPasteboard.readString(from: [other, selected, later], policy: allowed)
        #expect(empty == nil)
        #expect(missing == nil)
        #expect(value == "ok")
        #expect(other.requests.isEmpty)
        #expect(selected.requests == [utf8])
        #expect(later.inspections == 0)
        #expect(later.requests.isEmpty)
    }

    @Test("A strict read accepts one provider with multiple formats", arguments: ["", "é\na", "🌲"])
    func nativeProvider(_ text: String) async throws {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.html.identifier, visibility: .all) { reply in
            reply(Data("<b>other</b>".utf8), nil)
            return nil
        }
        provider.registerDataRepresentation(forTypeIdentifier: utf8, visibility: .all) { reply in
            DispatchQueue.global().async {
                reply(Data(text.utf8), nil)
            }
            return nil
        }

        let value = try await ProtectedPasteboard.readString(from: [provider], policy: policy.requiringSingleItem())
        #expect(value == text)
    }

    @Test("Invalid or oversized bytes stop selection at the first matching provider")
    func rejectedData() async {
        let first = RecordingProvider()
        let later = RecordingProvider()
        first.reply = { $0(Data(repeating: 0xFF, count: 5), nil) }
        await #expect(throws: ProtectedPasteboard.Error.payloadTooLarge(actual: 5, maximum: 4)) {
            try await ProtectedPasteboard.readString(from: [first, later], policy: policy)
        }
        first.reply = { $0(Data([0xFF]), nil) }
        await #expect(throws: ProtectedPasteboard.Error.invalidUTF8) {
            try await ProtectedPasteboard.readString(from: [first, later], policy: policy)
        }
        #expect(first.requests == [utf8, utf8])
        #expect(later.inspections == 0)
        #expect(later.requests.isEmpty)
    }

    @Test("A provider error takes precedence over returned bytes and later matches")
    func failedLoad() async {
        enum Failure: Error { case unavailable }
        let first = RecordingProvider()
        first.reply = { $0(Data("ok".utf8), Failure.unavailable) }
        let later = RecordingProvider()
        await #expect(throws: Failure.unavailable) {
            try await ProtectedPasteboard.readString(from: [first, later], policy: policy)
        }
        #expect(first.requests == [utf8])
        #expect(later.inspections == 0)
        #expect(later.requests.isEmpty)
    }

    @Test("A provider returning neither bytes nor an error fails the load")
    func missingPayload() async {
        let provider = RecordingProvider()
        provider.reply = { $0(nil, nil) }
        do {
            _ = try await ProtectedPasteboard.readString(from: [provider], policy: policy)
            Issue.record("Expected an unavailable item error")
        } catch {
            #expect((error as NSError).domain == NSItemProvider.errorDomain)
            #expect((error as NSError).code == NSItemProvider.ErrorCode.itemUnavailableError.rawValue)
        }
    }

    @Test("A provider can return CancellationError while the caller remains active")
    func providerCancellationError() async {
        let provider = RecordingProvider()
        provider.reply = { $0(nil, CancellationError()) }
        let task = Task {
            try await ProtectedPasteboard.readString(from: [provider], policy: policy)
        }
        await #expect(throws: CancellationError.self) { try await waitForResult(of: task) }
        #expect(!task.isCancelled)
        #expect(!provider.progress.isCancelled)
    }

    @Test("Cancellation before starting leaves the provider untouched")
    func cancelledBeforeStart() async {
        let provider = RecordingProvider()
        let task = Task {
            try await ProtectedPasteboard.readString(from: [provider], policy: policy)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await waitForResult(of: task) }
        #expect(provider.inspections == 0)
        #expect(provider.requests.isEmpty)
    }

    @Test("Cancellation during setup cancels the returned progress without waiting for a reply")
    func cancelledDuringStart() async {
        let provider = RecordingProvider()
        provider.reply = { _ in
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let task = Task {
            try await ProtectedPasteboard.readString(from: [provider], policy: policy)
        }
        await #expect(throws: CancellationError.self) { try await waitForResult(of: task) }
        #expect(provider.requests == [utf8])
        #expect(provider.progress.isCancelled)
    }

    @Test("Cancelling one read leaves a concurrent read intact despite late and duplicate replies")
    func independentReads() async throws {
        let first = RecordingProvider()
        let second = RecordingProvider()
        let (oldRead, oldReply) = try await startRead(from: first)
        defer { oldRead.cancel() }
        let (newRead, newReply) = try await startRead(from: second)
        defer { newRead.cancel() }

        oldRead.cancel()
        await #expect(throws: CancellationError.self) { try await waitForResult(of: oldRead) }
        #expect(first.progress.isCancelled)
        #expect(second.progress.isCancelled == false)

        oldReply(Data("old".utf8), nil)
        newReply(Data("new".utf8), nil)
        newReply(Data("new".utf8), nil)
        let text = try await waitForResult(of: newRead)
        #expect(text == "new")
        #expect(second.progress.isCancelled == false)
    }

    @Test("Cancellation wins when an inline reply has already been queued")
    func cancelledBeforeDelivery() async {
        let provider = RecordingProvider()
        provider.reply = { complete in
            complete(Data("old".utf8), nil)
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let task = Task {
            try await ProtectedPasteboard.readString(from: [provider], policy: policy)
        }
        await #expect(throws: CancellationError.self) { try await waitForResult(of: task) }
        #expect(provider.requests == [utf8])
    }

    // Wait for the request itself so the test never depends on scheduler timing.
    private func startRead(
        from provider: RecordingProvider
    ) async throws -> (Task<String?, any Error>, RecordingProvider.Completion) {
        let (replies, pending) = AsyncStream<RecordingProvider.Completion>.makeStream()
        provider.reply = { pending.yield($0) }
        let task = Task {
            defer { pending.finish() }
            return try await ProtectedPasteboard.readString(from: [provider], policy: policy)
        }
        let request = Task {
            var iterator = replies.makeAsyncIterator()
            let callback = await iterator.next()
            return try #require(callback)
        }
        do {
            return (task, try await waitForResult(of: request))
        } catch {
            task.cancel()
            throw error
        }
    }

    private struct ReadTimeout: Error {}

    // The Swift Testing time limit trait isn't available on our minimum iOS target.
    // A task group would still wait for a stuck read after cancelling it.
    private func waitForResult<Value: Sendable>(
        of task: Task<Value, any Error>
    ) async throws -> Value {
        let (results, pending) = AsyncStream<Result<Value, any Error>>.makeStream()
        let waiter = Task { _ = pending.yield(await task.result) }
        let timeout = Task {
            try await Task.sleep(nanoseconds: 60_000_000_000)
            pending.finish()
        }
        defer {
            waiter.cancel()
            timeout.cancel()
            pending.finish()
        }
        var iterator = results.makeAsyncIterator()
        guard let result = await iterator.next() else {
            task.cancel()
            throw ReadTimeout()
        }
        return try result.get()
    }
}

private final class RecordingProvider: NSItemProvider {
    typealias Completion = @Sendable (Data?, (any Error)?) -> Void

    var types: [UTType] = [.utf8PlainText]
    var reply: (@escaping Completion) -> Void = { $0(Data("ok".utf8), nil) }
    let progress = Progress(totalUnitCount: 1)
    private(set) var inspections = 0
    private(set) var requests: [String] = []

    override var registeredTypeIdentifiers: [String] {
        inspections += 1
        return types.map(\.identifier)
    }

    override func loadDataRepresentation(
        forTypeIdentifier typeIdentifier: String,
        completionHandler: @escaping Completion
    ) -> Progress {
        requests.append(typeIdentifier)
        reply(completionHandler)
        return progress
    }
}

#if canImport(UIKit)
private final class PasteTarget: UIResponder {
    private let policy: PasteboardReadPolicy
    private(set) var read: Task<String?, any Error>?

    init(policy: PasteboardReadPolicy) {
        self.policy = policy
        super.init()
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.utf8PlainText.identifier])
    }

    override func paste(itemProviders: [NSItemProvider]) {
        read = Task { [policy] in
            try await ProtectedPasteboard.readString(from: itemProviders, policy: policy)
        }
    }
}
#endif
