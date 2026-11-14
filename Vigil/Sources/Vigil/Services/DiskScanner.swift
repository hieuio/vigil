import Foundation

/// A node in the disk-space tree. Children are sorted largest first.
final class DiskNode: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    var size: Int64 = 0
    var children: [DiskNode] = []
    weak var parent: DiskNode?

    init(url: URL, isDirectory: Bool) { self.url = url; self.isDirectory = isDirectory }

    var id: URL { url }
    var name: String { url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent }
    var childrenOrNil: [DiskNode]? { isDirectory && !children.isEmpty ? children : nil }

    static func == (a: DiskNode, b: DiskNode) -> Bool { a.url == b.url }
    func hash(into h: inout Hasher) { h.combine(url) }

    func flatten() -> [DiskNode] { [self] + children.flatMap { $0.flatten() } }
}

/// Walks a volume or folder and sums allocated sizes. Hard links and APFS
/// clones share storage, so each (device, inode) / clone ID is counted once.
final class DiskScanner {
    private var seenInodes = Set<UInt64>()
    private(set) var filesScanned = 0
    private var cancelled = false

    func cancel() { cancelled = true }

    func scan(_ root: URL, progress: @escaping (Int, String) -> Void) -> DiskNode {
        seenInodes = []
        seenClones = []
        filesScanned = 0
        cancelled = false
        let node = DiskNode(url: root, isDirectory: true)
        walk(node, progress: progress)
        return node
    }

    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .linkCountKey, .fileResourceIdentifierKey, .isVolumeKey,
    ]

    private func walk(_ node: DiskNode, progress: (Int, String) -> Void) {
        guard !cancelled else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: node.url, includingPropertiesForKeys: Self.keys) else { return }
        var total: Int64 = 0
        for url in items {
            guard let v = try? url.resourceValues(forKeys: Set(Self.keys)), v.isSymbolicLink != true else { continue }
            if v.isDirectory == true {
                // Don't cross into other mounted volumes (e.g. /Volumes, /System/Volumes/Data firmlinks).
                if v.isVolume == true && url != node.url { continue }
                let child = DiskNode(url: url, isDirectory: true)
                child.parent = node
                walk(child, progress: progress)
                total += child.size
                node.children.append(child)
            } else {
                filesScanned += 1
                if filesScanned % 2000 == 0 { progress(filesScanned, url.deletingLastPathComponent().path) }
                if isDuplicate(url, linkCount: v.linkCount ?? 1) { continue }
                let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                let file = DiskNode(url: url, isDirectory: false)
                file.size = size
                file.parent = node
                total += size
                node.children.append(file)
            }
        }
        node.size = total
        node.children.sort { $0.size > $1.size }
        // Keep the tree light: collapse tiny files into nothing visible but keep their size in the parent.
        if node.children.count > 400 { node.children = Array(node.children.prefix(400)) }
    }

    private var seenClones = Set<UInt64>()

    /// True if this file's storage was already counted: a second hard link to
    /// the same inode, or a pure APFS clone (same clone ID = same data stream).
    private func isDuplicate(_ url: URL, linkCount: Int) -> Bool {
        if linkCount > 1 {
            var st = stat()
            if lstat(url.path, &st) == 0, !seenInodes.insert(UInt64(st.st_ino)).inserted { return true }
        }
        guard let clone = Self.cloneID(url), clone != 0 else { return false }
        return !seenClones.insert(clone).inserted
    }

    private static func cloneID(_ url: URL) -> UInt64? {
        var attrs = attrlist(bitmapcount: u_short(ATTR_BIT_MAP_COUNT), reserved: 0,
                             commonattr: attrgroup_t(ATTR_CMN_RETURNED_ATTRS),
                             volattr: 0, dirattr: 0, fileattr: 0, forkattr: attrgroup_t(ATTR_CMNEXT_CLONEID))
        var buf = [UInt8](repeating: 0, count: 64)
        guard getattrlist(url.path, &attrs, &buf, buf.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0
        else { return nil }
        // Layout: length (4) + attribute_set_t returned (20) + clone ID (8).
        return buf.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: UInt64.self) }
    }

    /// CSV export: path, size in bytes, type.
    static func csv(_ root: DiskNode) -> String {
        var lines = ["path,bytes,type"]
        for n in root.flatten() {
            let path = "\"" + n.url.path.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            lines.append("\(path),\(n.size),\(n.isDirectory ? "folder" : "file")")
        }
        return lines.joined(separator: "\n")
    }
}
