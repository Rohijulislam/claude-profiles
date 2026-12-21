import XCTest
@testable import ClaudeProfiles

final class AccountTests: XCTestCase {
    func testReadsEmailAndOrganization() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("acct-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"numStartups":3,"oauthAccount":{"emailAddress":"a@example.com","organizationName":"Example Inc","displayName":"Ann"}}"#.utf8).write(to: url)
        let info = Account.parse(url)
        XCTAssertEqual(info, AccountInfo(email: "a@example.com", organization: "Example Inc", name: "Ann"))
        XCTAssertEqual(info?.summary, "a@example.com · Example Inc")
    }

    func testNoAccountWhenSignedOutOrMissing() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("acct-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"numStartups":1}"#.utf8).write(to: url)
        XCTAssertNil(Account.parse(url))
        XCTAssertNil(Account.parse(url.appendingPathExtension("missing")))
    }
}

final class StorageTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("storage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ rel: String, bytes: Int, seed: UInt8 = 1, in dir: URL? = nil) throws -> URL {
        let url = (dir ?? root).appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31) &+ seed })
        try data.write(to: url)
        return url
    }

    func testReportSortsSpaceByKind() throws {
        let dir = root.appendingPathComponent("Claude-A")
        _ = try write("vm_bundles/b/rootfs.img", bytes: 300_000, in: dir)
        _ = try write("Cache/data", bytes: 100_000, in: dir)
        _ = try write("claude-code/bin", bytes: 50_000, in: dir)
        _ = try write("IndexedDB/x", bytes: 20_000, in: dir)
        let r = Storage.report(for: dir)
        XCTAssertGreaterThanOrEqual(r.vm, 300_000)
        XCTAssertGreaterThanOrEqual(r.caches, 100_000)
        XCTAssertGreaterThanOrEqual(r.code, 50_000)
        XCTAssertGreaterThanOrEqual(r.other, 20_000)
        XCTAssertEqual(r.total, r.vm + r.code + r.caches + r.other)
    }

    func testClearCachesRemovesOnlyCaches() throws {
        let dir = root.appendingPathComponent("Claude-A")
        _ = try write("Cache/data", bytes: 100_000, in: dir)
        _ = try write("GPUCache/data", bytes: 10_000, in: dir)
        let keep = try write("Local Storage/leveldb", bytes: 10_000, in: dir)
        let freed = Storage.clearCaches(in: dir)
        XCTAssertGreaterThanOrEqual(freed, 110_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Cache").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
    }

    func testSharingClonesIdenticalFilesOnly() throws {
        let a = root.appendingPathComponent("Claude-A"), b = root.appendingPathComponent("Claude-B")
        let size = 3 << 20
        let srcSame = try write("vm_bundles/claudevm.bundle/rootfs.img", bytes: size, in: a)
        let dstSame = try write("vm_bundles/claudevm.bundle/rootfs.img", bytes: size, in: b)
        _ = try write("vm_bundles/claudevm.bundle/sessiondata.img", bytes: size, seed: 1, in: a)
        let dstDiff = try write("vm_bundles/claudevm.bundle/sessiondata.img", bytes: size, seed: 9, in: b)
        let before = try Data(contentsOf: dstDiff)

        XCTAssertFalse(VMSharing.sharesBlocks(srcSame, dstSame))
        XCTAssertEqual(VMSharing.groups([a, b]).count, 2)
        XCTAssertEqual(VMSharing.estimate([a, b]).reclaimable, Int64(size) * 2)

        var last = 0.0
        let freed = try VMSharing.share([a, b]) { last = $0 }
        XCTAssertEqual(freed, Int64(size), "only the identical file is shared")
        XCTAssertEqual(last, 1, accuracy: 0.001)
        XCTAssertTrue(VMSharing.sharesBlocks(srcSame, dstSame))
        XCTAssertEqual(try Data(contentsOf: dstSame), try Data(contentsOf: srcSame))
        XCTAssertEqual(try Data(contentsOf: dstDiff), before, "a different file is left alone")
        XCTAssertEqual(VMSharing.estimate([a, b]), VMSharing.Estimate(reclaimable: Int64(size), shared: Int64(size)))

        // Running it again changes nothing.
        XCTAssertEqual(try VMSharing.share([a, b]), 0)

        // Copy-on-write: changing one profile's copy leaves the other intact.
        let h = try FileHandle(forWritingTo: dstSame)
        try h.write(contentsOf: Data([0xFF, 0xFE]))
        try h.close()
        XCTAssertNotEqual(try Data(contentsOf: dstSame), try Data(contentsOf: srcSame))
    }
}
