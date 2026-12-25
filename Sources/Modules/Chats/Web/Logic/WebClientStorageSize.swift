import Foundation

/// How much an account's data store takes on disk. WebKit keeps each
/// persistent store in
/// `~/Library/WebKit/<bundle id>/WebsiteDataStore/<uuid, lowercased>/`; it
/// offers no API for the size, so this measures that folder.
enum WebClientStorageSize {
    /// The store's folder under `library` for the app `bundleID`.
    static func folder(dataStoreID: UUID, library: URL, bundleID: String) -> URL {
        library
            .appendingPathComponent("WebKit", isDirectory: true)
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("WebsiteDataStore", isDirectory: true)
            .appendingPathComponent(dataStoreID.uuidString.lowercased(), isDirectory: true)
    }

    /// Bytes the files under `folder` take; nil when there is no folder
    /// (the account never loaded, or WebKit moved its stores).
    static func bytes(in folder: URL) -> Int64? {
        let fileManager = FileManager.default
        var isFolder: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return nil }
        var total: Int64 = 0
        for case let file as URL in walker {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }
}
