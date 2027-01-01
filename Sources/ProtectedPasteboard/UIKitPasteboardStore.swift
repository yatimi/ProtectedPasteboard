//
//  UIKitPasteboardStore.swift
//  ProtectedPasteboard
//
//  Created by Tommy on 04.08.2026.
//

#if canImport(UIKit)
import Foundation
import UIKit
import UniformTypeIdentifiers

/// A UIKit-backed pasteboard store.
@MainActor
public final class UIKitPasteboardStore: SingleItemPasteboardReading {
    fileprivate static let sharedSystemStore = UIKitPasteboardStore(pasteboard: .general)
    fileprivate static let sharedAppPasteboardStore = UIKitPasteboardStore(
        pasteboard: .withUniqueName()
    )

    private let pasteboard: UIPasteboard
    private var cachedSnapshot: PasteboardSnapshot?

    /// Wraps an existing UIKit pasteboard.
    public init(pasteboard: UIPasteboard) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int {
        pasteboard.changeCount
    }

    public func snapshot() -> PasteboardSnapshot {
        let observedChangeCount = changeCount
        if let cachedSnapshot, cachedSnapshot.changeCount == observedChangeCount {
            return cachedSnapshot
        }

        for _ in 0..<2 {
            let initialChangeCount = changeCount
            let snapshot = makeSnapshot(changeCount: initialChangeCount)
            guard changeCount == initialChangeCount else {
                continue
            }

            cachedSnapshot = snapshot
            return snapshot
        }

        let fallbackChangeCount = changeCount
        return makeSnapshot(changeCount: fallbackChangeCount)
    }

    @discardableResult
    public func replaceItems(
        _ items: [PasteboardItem],
        options: PasteboardWriteOptions
    ) throws -> Int {
        let payload = try items.map { item in
            try item.representations.reduce(into: [String: Any]()) { values, representation in
                values[representation.type.identifier] = try pasteboardValue(for: representation)
            }
        }

        var uiOptions: [UIPasteboard.OptionsKey: Any] = [
            .localOnly: options.localOnly,
        ]
        if let expirationDate = options.expirationDate {
            uiOptions[.expirationDate] = expirationDate
        }

        pasteboard.setItems(payload, options: uiOptions)
        cachedSnapshot = nil
        return pasteboard.changeCount
    }

    public func readFirstRepresentation(
        ofExactType requestedType: UTType
    ) throws -> PasteboardItem.Representation? {
        // UIKit may resolve parent types. Check fresh identifiers before requesting bytes.
        let initialChangeCount = changeCount
        let identifier = requestedType.identifier
        let types = pasteboard.types(forItemSet: nil)
        guard let index = types?.firstIndex(where: { $0.contains(identifier) }),
              changeCount == initialChangeCount else {
            return nil
        }

        guard let representation = readRepresentation(ofExactType: requestedType, at: index),
              changeCount == initialChangeCount else {
            return nil
        }
        return representation
    }

    /// Reads one exact representation if the pasteboard contains a single item.
    ///
    /// UIKit can batch changes. Checks around selection and loading detect
    /// observable changes but cannot guarantee an atomic read.
    public func readRepresentationFromSingleItem(
        ofExactType type: UTType
    ) throws -> PasteboardItem.Representation? {
        try readStableSingleItem(
            numberOfItems: { pasteboard.numberOfItems },
            hasExactType: { pasteboard.types.contains(type.identifier) },
            load: { readRepresentation(ofExactType: type, at: 0) }
        )
    }

    private func readRepresentation(
        ofExactType requestedType: UTType,
        at index: Int
    ) -> PasteboardItem.Representation? {
        let identifier = requestedType.identifier
        let itemSet = IndexSet(integer: index)
        let data: Data?
        if requestedType == .url {
            // Preserve PasteboardItem.url's UTF-8 encoding for native URL objects.
            let value = pasteboard.values(forPasteboardType: identifier, inItemSet: itemSet)?.first
            if let url = value as? URL {
                data = Data(url.absoluteString.utf8)
            } else {
                data = value as? Data
            }
        } else {
            data = pasteboard.data(forPasteboardType: identifier, inItemSet: itemSet)?.first
        }
        guard let data else {
            return nil
        }
        return PasteboardItem.Representation(type: requestedType, data: data)
    }

    @discardableResult
    public func removeAllItems() -> Int {
        pasteboard.items = []
        cachedSnapshot = nil
        return pasteboard.changeCount
    }

    private func pasteboardValue(for representation: PasteboardItem.Representation) throws -> Any {
        guard representation.type == .url else {
            return representation.data
        }

        // UIKit's URL accessor expects a native object. Reject implicit URL repairs.
        guard let string = String(data: representation.data, encoding: .utf8),
              !string.isEmpty,
              let url = URL(string: string),
              url.absoluteString == string else {
            throw ProtectedPasteboard.ValidationError.invalidURL
        }
        return url as NSURL
    }

    private func makeSnapshot(changeCount: Int) -> PasteboardSnapshot {
        let items = pasteboard.types(forItemSet: nil)?.map { identifiers in
            PasteboardSnapshot.Item(typeIdentifiers: identifiers)
        } ?? []
        return PasteboardSnapshot(changeCount: changeCount, items: items)
    }
}

public extension ProtectedPasteboard {
    /// The app-wide production facade backed by system and app pasteboards.
    static let shared = ProtectedPasteboard(
        systemStore: UIKitPasteboardStore.sharedSystemStore,
        appPasteboardStore: UIKitPasteboardStore.sharedAppPasteboardStore
    )
}
#endif
