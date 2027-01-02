//
//  ProtectedPasteboard.swift
//  ProtectedPasteboard
//
//  Created by Tommy on 04.08.2026.
//

import Foundation
import UniformTypeIdentifiers

/// A policy-enforcing facade over system and app pasteboards.
@MainActor
public final class ProtectedPasteboard {
    /// An opaque handle for conditionally clearing one write.
    ///
    /// Receipts are bound to the `ProtectedPasteboard` instance that created
    /// them. Cleanup remains best-effort because the operating system does not
    /// provide an atomic compare-and-clear operation.
    public struct Receipt: Sendable, Equatable {
        /// Where the content was written.
        public let location: PasteboardLocation

        /// The date at which the write occurred.
        public let writtenAt: Date

        /// The requested operating-system expiration date, if any.
        public let expirationDate: Date?

        fileprivate let writeID: UUID
        fileprivate let changeCount: Int

        /// Returns whether the requested expiration date has passed.
        public func isExpired(at date: Date = Date()) -> Bool {
            guard let expirationDate else {
                return false
            }
            return date >= expirationDate
        }
    }

    /// Errors produced while enforcing a policy or decoding content.
    public enum Error: Swift.Error, Sendable, Equatable, LocalizedError {
        case prohibited(reason: String)
        case emptyWrite
        case invalidMaximumByteCount
        case payloadTooLarge(actual: Int, maximum: Int)
        case disallowedType(String)
        case invalidUTF8

        public var errorDescription: String? {
            switch self {
            case let .prohibited(reason):
                "Pasteboard writes are prohibited: \(reason)"
            case .emptyWrite:
                "At least one pasteboard item is required."
            case .invalidMaximumByteCount:
                "Maximum byte count must be greater than zero."
            case let .payloadTooLarge(actual, maximum):
                "The pasteboard payload is \(actual) bytes; the policy allows \(maximum) bytes."
            case let .disallowedType(identifier):
                "The policy does not allow the representation type \(identifier)."
            case .invalidUTF8:
                "The selected UTF-8 representation contains invalid data."
            }
        }
    }

    /// Errors validating a resolved deadline or a store representation.
    public enum ValidationError: Swift.Error, Sendable, Equatable, LocalizedError {
        /// The resolved expiration must be finite and later than the write date.
        case invalidExpirationDate
        /// A URL representation could not be decoded as a URL.
        case invalidURL
        /// The store returned a different representation than requested.
        case unexpectedRepresentationType

        public var errorDescription: String? {
            switch self {
            case .invalidExpirationDate:
                "The expiration date must be finite and in the future."
            case .invalidURL:
                "The URL representation is invalid."
            case .unexpectedRepresentationType:
                "The store returned an unexpected representation type."
            }
        }
    }

    // UIKit may batch change counts across multiple writes in one event loop.
    private enum ReceiptState: Equatable {
        case current(UUID)
        case mutating
        case overlapped
    }

    private var receiptStates: [ObjectIdentifier: ReceiptState] = [:]
    private let systemStore: any PasteboardStore
    private let appPasteboardStore: any PasteboardStore
    private let now: () -> Date

    /// Creates a facade with explicit, replaceable storage dependencies.
    public init(
        systemStore: any PasteboardStore,
        appPasteboardStore: any PasteboardStore,
        now: @escaping () -> Date = Date.init
    ) {
        self.systemStore = systemStore
        self.appPasteboardStore = appPasteboardStore
        self.now = now
    }

    /// Writes one item after enforcing every rule in `policy`.
    @discardableResult
    public func write(
        _ item: PasteboardItem,
        policy: PasteboardPolicy
    ) throws -> Receipt {
        try write(policy: policy) { [item] }
    }

    /// Writes multiple items after enforcing every rule in `policy`.
    @discardableResult
    public func write(
        _ items: [PasteboardItem],
        policy: PasteboardPolicy
    ) throws -> Receipt {
        try write(policy: policy) { items }
    }

    /// Writes UTF-8 text. A prohibited policy rejects the string before encoding it.
    @discardableResult
    public func write(
        _ text: String,
        policy: PasteboardPolicy
    ) throws -> Receipt {
        try write(policy: policy) { [.text(text)] }
    }

    private func write(
        policy: PasteboardPolicy,
        makeItems: () -> [PasteboardItem]
    ) throws -> Receipt {
        let configuration: PasteboardPolicy.Configuration
        switch policy {
        case let .allowed(value):
            configuration = value
        case let .prohibited(reason):
            throw Error.prohibited(reason: reason)
        }

        let items = makeItems()
        try validate(items, configuration: configuration)

        let writeDate = now()
        let expirationDate = configuration.expiration.date(relativeTo: writeDate)
        if let expirationDate {
            guard expirationDate.timeIntervalSinceReferenceDate.isFinite,
                  expirationDate > writeDate else {
                throw ValidationError.invalidExpirationDate
            }
        }

        let options = PasteboardWriteOptions(
            localOnly: configuration.destination.localOnly,
            expirationDate: expirationDate
        )
        let target = store(for: configuration.destination)
        let writeID = UUID()
        let changeCount = try mutate(target, writeID: writeID) {
            try target.replaceItems(items, options: options)
        }
        return Receipt(
            location: configuration.destination.location,
            writtenAt: writeDate,
            expirationDate: expirationDate,
            writeID: writeID,
            changeCount: changeCount
        )
    }

    /// Inspects types and change count without decoding item payloads.
    public func inspect(
        location: PasteboardLocation = .system
    ) -> PasteboardSnapshot {
        store(at: location).snapshot()
    }

    /// Reads the first item advertising the exact requested type.
    ///
    /// UIKit can synthesize representations. An advertised type does not identify
    /// the original source format.
    ///
    /// Read the current store only after an explicit user action. For text from
    /// a system paste control, pass its providers to ``readString(from:policy:)``.
    /// UIKit may materialize data before the size limit can be enforced.
    public func readDataAfterUserAction(
        ofExactType type: UTType,
        maximumByteCount: Int,
        from location: PasteboardLocation = .system
    ) throws -> Data? {
        try defaultReader(from: location, maximumByteCount: maximumByteCount)
            .readDataAfterUserAction(ofExactType: type)
    }

    /// Reads the first exact UTF-8 plain-text representation after a user action.
    ///
    /// Use ``readString(from:policy:)`` when the action supplies item providers.
    public func readStringAfterUserAction(
        from location: PasteboardLocation = .system,
        maximumByteCount: Int = 64 * 1_024
    ) throws -> String? {
        try defaultReader(from: location, maximumByteCount: maximumByteCount)
            .readStringAfterUserAction()
    }

    /// Returns whether metadata advertises a representation conforming to `type`.
    ///
    /// This method does not intentionally decode pasteboard payloads. An
    /// advertised representation may still fail to load when the user pastes.
    public func advertisesContent(
        conformingTo type: UTType,
        at location: PasteboardLocation = .system
    ) -> Bool {
        inspect(location: location).items.lazy
            .flatMap(\.typeIdentifiers)
            .contains { identifier in
                UTType(identifier)?.conforms(to: type) == true
            }
    }

    /// Clears only the latest write by this facade at the receipt's location,
    /// provided its observed change count is still current.
    ///
    /// Returns `false` during a mutation of the same store. If a callback performs
    /// another mutation on that store, neither receipt can authorize cleanup.
    /// This is best-effort because `UIPasteboard` has no atomic compare-and-clear API.
    @discardableResult
    public func clear(ifCurrent receipt: Receipt) -> Bool {
        let target = store(at: receipt.location)
        let key = ObjectIdentifier(target)
        // A custom changeCount getter may synchronously write through this facade.
        guard receiptStates[key] == .current(receipt.writeID),
              target.changeCount == receipt.changeCount,
              receiptStates[key] == .current(receipt.writeID) else {
            return false
        }
        clear(location: receipt.location)
        return true
    }

    /// Explicitly clears the selected destination regardless of current content.
    public func clear(location: PasteboardLocation) {
        let target = store(at: location)
        _ = mutate(target, writeID: nil) { target.removeAllItems() }
    }

    private func mutate(
        _ store: any PasteboardStore,
        writeID: UUID?,
        _ operation: () throws -> Int
    ) rethrows -> Int {
        let key = ObjectIdentifier(store)
        let previous = receiptStates[key]
        if previous == .mutating || previous == .overlapped {
            // Return order cannot tell us which mutation took effect last.
            let count = try operation()
            receiptStates[key] = .overlapped
            return count
        }

        receiptStates[key] = .mutating
        var next = previous
        defer {
            // Restore the old receipt on failure only if no nested mutation succeeded.
            receiptStates[key] = receiptStates[key] == .overlapped ? nil : next
        }
        let count = try operation()
        next = writeID.map(ReceiptState.current)
        return count
    }

    func readRepresentation(
        ofExactType type: UTType,
        from location: PasteboardLocation,
        requiresSingleItem: Bool
    ) throws -> PasteboardItem.Representation? {
        let target = store(at: location)
        guard requiresSingleItem else {
            return try target.readFirstRepresentation(ofExactType: type)
        }
        guard let singleItemStore = target as? any SingleItemPasteboardReading else {
            throw PasteboardReadPolicy.ItemSelectionError.unsupportedByStore
        }
        return try singleItemStore.readRepresentationFromSingleItem(ofExactType: type)
    }

    private func defaultReader(
        from location: PasteboardLocation,
        maximumByteCount: Int
    ) throws -> Reader {
        let policy = try PasteboardReadPolicy(allowedTypes: .any, maximumByteCount: maximumByteCount)
        return reader(policy: policy, from: location)
    }

    private func validate(
        _ items: [PasteboardItem],
        configuration: PasteboardPolicy.Configuration
    ) throws {
        guard items.isEmpty == false else {
            throw Error.emptyWrite
        }

        for representation in items.lazy.flatMap(\.representations) {
            try configuration.allowedTypes.validate(representation.type)
        }

        guard let maximum = configuration.maximumPayloadSize else {
            return
        }

        var total = 0
        for representation in items.lazy.flatMap(\.representations) {
            let sum = total.addingReportingOverflow(representation.data.count)
            guard !sum.overflow else {
                throw Error.payloadTooLarge(actual: .max, maximum: maximum)
            }
            total = sum.partialValue
        }
        guard total <= maximum else {
            throw Error.payloadTooLarge(actual: total, maximum: maximum)
        }
    }

    private func store(
        for destination: PasteboardPolicy.Configuration.Destination
    ) -> any PasteboardStore {
        store(at: destination.location)
    }

    private func store(at location: PasteboardLocation) -> any PasteboardStore {
        switch location {
        case .system:
            systemStore
        case .appPasteboard:
            appPasteboardStore
        }
    }
}

private extension PasteboardPolicy.Configuration.Destination {
    var location: PasteboardLocation {
        switch self {
        case .system:
            .system
        case .appPasteboard:
            .appPasteboard
        }
    }

    var localOnly: Bool {
        switch self {
        case let .system(universalClipboard):
            universalClipboard == .disabled
        case .appPasteboard:
            true
        }
    }
}
