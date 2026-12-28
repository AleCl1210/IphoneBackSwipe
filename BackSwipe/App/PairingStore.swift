import Foundation

/// Salva il pairing file importato in Application Support/pairingFile.plist.
enum PairingStore {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("pairingFile.plist")
    }

    static var hasPairingFile: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static func importFile(from url: URL) throws {
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else {
            throw NSError(domain: "BackSwipe", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Il file selezionato e vuoto."])
        }
        try data.write(to: fileURL, options: .atomic)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
