import Darwin
import Foundation

/// How much disk a profile uses, by kind.
struct StorageReport: Equatable {
    var total: Int64 = 0
    var vm: Int64 = 0
    var code: Int64 = 0
    var caches: Int64 = 0
    var other: Int64 { max(0, total - vm - code - caches) }
}

enum Storage {
    /// Chromium caches Claude rebuilds on its own. Cleared only while the
    /// profile is quit.
    static let cacheFolders = ["Cache", "Cache.noindex", "Code Cache", "GPUCache", "GPUPersistentCache",
                               "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache"]

    static func report(for dataDir: URL) -> StorageReport {
        var r = StorageReport()
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: nil) else { return r }
        for child in children {
            let size = allocatedSize(child)
            let name = child.lastPathComponent
            r.total += size
            if name == "vm_bundles" { r.vm += size }
            else if cacheFolders.contains(name) { r.caches += size }
            else if name.hasPrefix("claude-code") || name == "claude-config" { r.code += size }
        }
        return r
    }

    /// Disk blocks used, not file lengths: sparse VM images count for what
    /// they really take.
    static func allocatedSize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
            return Int64(v.totalFileAllocatedSize ?? 0)
        }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Removes the rebuildable caches. Returns the bytes freed.
    @discardableResult
    static func clearCaches(in dataDir: URL) -> Int64 {
        var freed: Int64 = 0
        for name in cacheFolders {
            let url = dataDir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let size = allocatedSize(url)
            if (try? FileManager.default.removeItem(at: url)) != nil { freed += size }
        }
        return freed
    }
}

/// Every profile downloads its own copy of Claude's VM (vm_bundles, about
/// 12 GB). Files that are byte-for-byte the same can share their disk blocks
/// through APFS clones: each profile still sees its own file, and a later
/// change to one copies just the changed blocks.
enum VMSharing {
    struct Estimate: Equatable {
        /// Could be freed (same name and size; verified byte by byte when shared).
        var reclaimable: Int64 = 0
        /// Already sharing blocks.
        var shared: Int64 = 0
    }

    /// A file present in two or more profiles with the same size.
    struct Group {
        let relativePath: String
        let size: Int64
        /// Canonical copy first.
        let files: [URL]
    }

    static let minimumSize: Int64 = 1 << 20

    static func root(_ dataDir: URL) -> URL { dataDir.appendingPathComponent("vm_bundles") }

    static func groups(_ dataDirs: [URL]) -> [Group] {
        var byKey: [String: [URL]] = [:]
        var order: [String] = []
        for dir in dataDirs {
            let base = root(dir)
            guard let walker = FileManager.default.enumerator(
                at: base, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]) else { continue }
            for case let file as URL in walker {
                guard let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
                      v.isRegularFile == true, v.isSymbolicLink != true,
                      let size = v.fileSize, Int64(size) >= minimumSize else { continue }
                let rel = String(file.standardizedFileURL.path.dropFirst(base.standardizedFileURL.path.count))
                let key = "\(rel)|\(size)"
                if byKey[key] == nil { order.append(key) }
                byKey[key, default: []].append(file)
            }
        }
        return order.compactMap { key in
            guard let files = byKey[key], files.count > 1 else { return nil }
            let parts = key.split(separator: "|")
            return Group(relativePath: String(parts[0]), size: Int64(parts[1]) ?? 0, files: files)
        }
    }

    static func estimate(_ dataDirs: [URL]) -> Estimate {
        var e = Estimate()
        for g in groups(dataDirs) {
            for other in g.files.dropFirst() {
                if sharesBlocks(g.files[0], other) { e.shared += g.size } else { e.reclaimable += g.size }
            }
        }
        return e
    }

    /// True when both files start on the same physical block: they are APFS
    /// clones of each other (checked at the start, middle and end).
    static func sharesBlocks(_ a: URL, _ b: URL) -> Bool {
        guard let size = (try? a.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 else { return false }
        for offset in [0, size / 2, max(0, size - 4096)] {
            guard let pa = physicalOffset(a, at: off_t(offset)), let pb = physicalOffset(b, at: off_t(offset)),
                  pa == pb else { return false }
        }
        return true
    }

    private static func physicalOffset(_ url: URL, at offset: off_t) -> off_t? {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = log2phys()
        info.l2p_contigbytes = 1
        info.l2p_devoffset = offset
        guard fcntl(fd, F_LOG2PHYS_EXT, &info) != -1 else { return nil }
        return info.l2p_devoffset
    }

    /// Byte-for-byte comparison, stopping at the first difference.
    static func identical(_ a: URL, _ b: URL, progress: (Int64) -> Void = { _ in }) -> Bool {
        guard let ha = try? FileHandle(forReadingFrom: a), let hb = try? FileHandle(forReadingFrom: b) else { return false }
        defer { try? ha.close(); try? hb.close() }
        let chunk = 8 << 20
        while true {
            let da = (try? ha.read(upToCount: chunk)) ?? Data()
            let db = (try? hb.read(upToCount: chunk)) ?? Data()
            if da != db { return false }
            if da.isEmpty { return true }
            progress(Int64(da.count))
        }
    }

    /// Replaces each identical copy with a clone of the canonical one.
    /// Every profile involved must be quit. Returns the bytes freed.
    static func share(_ dataDirs: [URL], progress: @escaping (Double) -> Void = { _ in }) throws -> Int64 {
        let work = groups(dataDirs).flatMap { g in
            g.files.dropFirst().filter { !sharesBlocks(g.files[0], $0) }.map { (source: g.files[0], target: $0, size: g.size) }
        }
        let total = max(1, work.reduce(Int64(0)) { $0 + $1.size })
        var done: Int64 = 0
        var freed: Int64 = 0
        for item in work {
            let start = done
            let same = identical(item.source, item.target) { n in
                done = min(start + item.size, done + n)
                progress(Double(done) / Double(total))
            }
            done = start + item.size
            progress(Double(done) / Double(total))
            guard same else { continue }
            let temp = item.target.deletingLastPathComponent()
                .appendingPathComponent(".\(item.target.lastPathComponent).cp-share")
            try? FileManager.default.removeItem(at: temp)
            guard clonefile(item.source.path, temp.path, 0) == 0 else {
                throw AppError("Couldn't share \(item.target.lastPathComponent): \(String(cString: strerror(errno)))")
            }
            // Atomic swap: the profile always sees a complete file.
            guard rename(temp.path, item.target.path) == 0 else {
                try? FileManager.default.removeItem(at: temp)
                throw AppError("Couldn't replace \(item.target.lastPathComponent): \(String(cString: strerror(errno)))")
            }
            freed += item.size
        }
        return freed
    }
}

extension Int64 {
    var byteString: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
