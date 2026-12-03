import XCTest
@testable import STV

/// `WebDAVSync.syncNow` 的单设备流程与 ETag 冲突重试（内存 WebDAV 桩，真实的导出 / 恢复）。
@MainActor
final class WebDAVSyncFlowTests: XCTestCase {
    private static let localKey = "stv.synctest.local"
    private static let remoteKey = "stv.synctest.remote"
    private static let cmsKey = "stv.cms.sites"

    private var savedTransport: (any WebDAVTransport)?
    private var savedBaseStore: SyncBaseStore?
    private var savedCache: Sync2Cache?
    private var savedConfig: (url: String, user: String, password: String, folder: String, auto: Bool)?
    private var savedCMS: Data?

    override func setUp() async throws {
        let sync = WebDAVSync.shared
        savedTransport = sync.transport
        savedBaseStore = sync.baseStore
        savedCache = sync.sync2Cache
        savedConfig = (sync.serverURL, sync.username, sync.password, sync.remoteFolder, sync.autoSync)
        savedCMS = UserDefaults.standard.data(forKey: Self.cmsKey)
        sync.serverURL = "https://dav.example.invalid/dav"
        sync.username = "tester"
        sync.password = "secret"
        sync.remoteFolder = "iDuanJu-test"
        sync.baseStore = SyncBaseStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("sync-base-\(UUID().uuidString).json"))
        sync.sync2Cache = Sync2Cache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("sync2-\(UUID().uuidString)"))
    }

    override func tearDown() async throws {
        let sync = WebDAVSync.shared
        sync.baseStore.remove()
        try? FileManager.default.removeItem(at: sync.sync2Cache.directory)
        if let savedCache { sync.sync2Cache = savedCache }
        if let savedTransport { sync.transport = savedTransport }
        if let savedBaseStore { sync.baseStore = savedBaseStore }
        if let savedConfig {
            (sync.serverURL, sync.username, sync.password, sync.remoteFolder, sync.autoSync) = savedConfig
            sync.saveConfig()
        }
        UserDefaults.standard.removeObject(forKey: Self.localKey)
        UserDefaults.standard.removeObject(forKey: Self.remoteKey)
        UserDefaults.standard.set(savedCMS, forKey: Self.cmsKey)
        CMSStore.shared.reloadFromDefaults()
    }

    func testSingleDeviceLocalChangeIsNotRevertedAndRemoteChangeIsPulled() async throws {
        let server = InMemoryWebDAV()
        WebDAVSync.shared.transport = server
        let defaults = UserDefaults.standard
        defaults.set("v1", forKey: Self.localKey)

        _ = try await WebDAVSync.shared.syncNow()
        let firstCondition = await server.lastCondition
        XCTAssertEqual(firstCondition, .ifNoneMatch, "云端没有文件时带 If-None-Match: *")
        XCTAssertNotNil(WebDAVSync.shared.baseStore.load(target: try baseTarget()), "首次同步建立基线")

        defaults.set("v2", forKey: Self.localKey)
        _ = try await WebDAVSync.shared.syncNow()
        XCTAssertEqual(defaults.string(forKey: Self.localKey), "v2", "本机改过的设置不能被云端旧值还原")
        let uploaded = try await remoteDefaults(server)
        XCTAssertEqual(uploaded[Self.localKey] as? String, "v2")
        let secondCondition = await server.lastCondition
        if case .ifMatch = secondCondition {} else { XCTFail("覆盖云端时带 If-Match") }

        try await server.editDefaults { $0[Self.remoteKey] = "from-peer" }
        _ = try await WebDAVSync.shared.syncNow()
        XCTAssertEqual(defaults.string(forKey: Self.remoteKey), "from-peer", "云端改的设置照常拉下来")
        XCTAssertEqual(defaults.string(forKey: Self.localKey), "v2")
    }

    func testRemoteTombstoneRemovesLocalCMSSite() async throws {
        let server = InMemoryWebDAV()
        WebDAVSync.shared.transport = server
        let sites = [CMSSite(key: "ut-sync-a", name: "A", api: "https://a.example/api"), CMSSite(key: "ut-sync-b", name: "B", api: "https://b.example/api")]
        UserDefaults.standard.set(try JSONEncoder().encode(sites), forKey: Self.cmsKey)
        CMSStore.shared.reloadFromDefaults()
        _ = try await WebDAVSync.shared.syncNow()

        try await server.editArchive { archive in
            archive.portable?.cmsSites?.removeAll { $0.key == "ut-sync-b" }
            archive.portable?.configTombstones = ["cmsSites": ["ut-sync-b": Int64(Date().timeIntervalSince1970 * 1000)]]
        }
        _ = try await WebDAVSync.shared.syncNow()
        XCTAssertEqual(CMSStore.shared.sites.map(\.key), ["ut-sync-a"], "删除记录删掉对应的采集站")
        let uploaded = try await server.archive()
        XCTAssertNotNil(uploaded.portable?.configTombstones?["cmsSites"]?["ut-sync-b"], "删除记录继续带上")
    }

    func testPreconditionFailureRetriesWholeRound() async throws {
        let server = InMemoryWebDAV()
        WebDAVSync.shared.transport = server
        _ = try await WebDAVSync.shared.syncNow()
        // v2 无变化时不做任何 PUT，必须制造一次真实改动才会触发 manifest 写入。
        UserDefaults.standard.set("v-next", forKey: Self.localKey)
        await server.failNextPuts(1)
        _ = try await WebDAVSync.shared.syncNow()
        let attempts = await server.putAttempts
        XCTAssertEqual(attempts, 3, "首次上传 1 次 + 412 后整轮重来 2 次")

        UserDefaults.standard.set("v-conflict", forKey: Self.localKey)
        await server.failNextPuts(WebDAVSync.maxConflictAttempts)
        do {
            _ = try await WebDAVSync.shared.syncNow()
            XCTFail("连续 412 应报错")
        } catch WebDAVSync.SyncError.conflictRetriesExhausted(let attempts) {
            XCTAssertEqual(attempts, WebDAVSync.maxConflictAttempts)
        }
    }

    // MARK: 工具

    private func baseTarget() throws -> String {
        let sync = WebDAVSync.shared
        let target = try WebDAVSync.buildTarget(serverURL: sync.serverURL, folder: sync.remoteFolder, username: sync.username, password: sync.password)
        return sync.baseTarget(target)
    }

    private func remoteDefaults(_ server: InMemoryWebDAV) async throws -> [String: Any] {
        SyncArchiveDoc.defaultsPlist(try await server.archive()) ?? [:]
    }
}
