import Foundation

/// Expands any mix of dropped or selected files and folders into a sorted,
/// deduplicated list of supported audiobook source documents (`.pdf`, `.epub`).
enum DocumentFolderScanner {
    static let supportedExtensions: Set<String> = ["pdf", "epub"]

    static func collectSupportedFiles(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var collected: [URL] = []
        var seen: Set<String> = []

        func appendIfSupported(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else { return }
            let key = fileURL.standardizedFileURL.path
            guard seen.insert(key).inserted else { return }
            collected.append(fileURL)
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                appendIfSupported(url)
                continue
            }

            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            var folderFiles: [URL] = []
            for case let child as URL in enumerator {
                if child.lastPathComponent == "__MACOSX" {
                    enumerator.skipDescendants()
                    continue
                }
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey])
                if values?.isDirectory == true { continue }
                if supportedExtensions.contains(child.pathExtension.lowercased()) {
                    folderFiles.append(child)
                }
            }
            folderFiles.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            for file in folderFiles { appendIfSupported(file) }
        }
        return collected
    }
}
