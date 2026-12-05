import Foundation
import Testing
@testable import Shubi

/// Runs every scanner against this Mac: results vary, but IDs must be unique (Table requires it).
struct ScannerTests {
    @Test(arguments: ["browser", "appCaches", "orphanedData", "simulators", "runtimes", "deviceSupport", "derivedData", "previews",
                      "testDevices", "archives", "logs", "ai", "packages"])
    func scanResultsHaveUniqueIDs(_ scanner: String) async throws {
        let items: [ScanItem] = switch scanner {
        case "browser": await BrowserScanner.scan()
        case "appCaches": await LibraryScanner.appCaches()
        case "orphanedData": await LibraryScanner.orphanedData()
        case "simulators": try await DeveloperScanner.simulators()
        case "runtimes": try await DeveloperScanner.runtimes()
        case "deviceSupport": await DeveloperScanner.deviceSupport()
        case "derivedData": await DeveloperScanner.derivedData()
        case "previews": await DeveloperScanner.previews()
        case "testDevices": await DeveloperScanner.testDevices()
        case "archives": await DeveloperScanner.archives()
        case "logs": await LibraryScanner.oldLogs()
        case "ai": await AIScanner.scan(.all)
        default: try await PackageCacheScanner.scan()
        }
        #expect(Set(items.map(\.id)).count == items.count)
    }

    /// A lone "Cache" folder isn't enough: only a Chromium profile's caches are taken, and never its settings.
    @Test func chromiumCachesNeedAChromiumProfile() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Shubi-electron-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let electron = root.appending(path: "Code"), other = root.appending(path: "Other")
        for path in ["Code/Cache", "Code/GPUCache", "Code/Service Worker/CacheStorage", "Code/User", "Other/Cache"] {
            try FileManager.default.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
        }
        #expect(Set(LibraryScanner.chromiumCaches(in: electron).map(\.lastPathComponent)) == ["Cache", "GPUCache"])
        #expect(LibraryScanner.chromiumCaches(in: other).isEmpty)
    }

    /// A folder an app still writes to keeps its recent files; a quiet one goes whole.
    @Test func oldLogsKeepRecentFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Shubi-logs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cutoff = Date.now.addingTimeInterval(-LibraryScanner.logRetention)
        func file(_ path: String, daysAgo: Double) throws -> URL {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-daysAgo * 86_400)],
                                                  ofItemAtPath: url.path(percentEncoded: false))
            return url
        }
        let stale = try file("Active/old.log", daysAgo: 40)
        _ = try file("Active/new.log", daysAgo: 1)
        let quietA = try file("Quiet/a.log", daysAgo: 60)
        let quietB = try file("Quiet/sub/b.log", daysAgo: 45)
        _ = try file("Fresh/c.log", daysAgo: 2)

        #expect(LibraryScanner.oldLogs(in: root.appending(path: "Active"), before: cutoff).map(\.lastPathComponent) == [stale.lastPathComponent])
        // Files, never the folder: anything written to it after the scan stays.
        #expect(Set(LibraryScanner.oldLogs(in: root.appending(path: "Quiet"), before: cutoff).map(\.lastPathComponent))
                == [quietA.lastPathComponent, quietB.lastPathComponent])
        #expect(LibraryScanner.oldLogs(in: root.appending(path: "Fresh"), before: cutoff).isEmpty)
    }

    /// Poetry's and pnpm's caches give up everything but their environments; a model store keeps its files listed, and
    /// the cleaner refuses each one.
    @Test func cacheTargetsLeaveKeptFoldersOut() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "Shubi-caches-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let caches = home.appending(path: "Library/Caches")
        for path in ["pypoetry/cache", "pypoetry/artifacts", "pypoetry/virtualenvs/app-py3.12", "pnpm/dlx/abc", "llama.cpp/a.gguf", "llama.cpp/b.gguf"] {
            try FileManager.default.createDirectory(at: caches.appending(path: path), withIntermediateDirectories: true)
        }
        #expect(Set(LibraryScanner.cacheTargets(of: caches.appending(path: "pypoetry"), home: home).map(\.lastPathComponent)) == ["cache", "artifacts"])
        #expect(LibraryScanner.cacheTargets(of: caches.appending(path: "pnpm"), home: home).isEmpty)
        let models = LibraryScanner.cacheTargets(of: caches.appending(path: "llama.cpp"), home: home)
        #expect(Set(models.map(\.lastPathComponent)) == ["a.gguf", "b.gguf"])
        for model in models { #expect(!Cleaner.isAllowed(model, as: .cache, home: home)) }
    }

    /// Smart Clean keeps each device model's newest symbols for 90 days; a model's older versions and a device gone that
    /// long go, and every version stays listed.
    @Test func smartCleanKeepsEachDeviceModelsRecentSymbols() throws {
        let xcode = FileManager.default.temporaryDirectory.appending(path: "Shubi-xcode-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: xcode) }
        for (path, daysAgo) in [("iOS DeviceSupport/iPhone17,3 27.0 (24A437)", 80.0), ("iOS DeviceSupport/iPhone17,3 27.2.1 (24B156)", 5),
                                ("iOS DeviceSupport/iPhone18,2 26.1 (23B85)", 60), ("iOS DeviceSupport/iPhone15,2 18.0 (22A3354)", 200),
                                ("iOS DeviceSupport/17.2 (21C62)", 100), ("iOS DeviceSupport/26.0 (23A341)", 20),
                                ("iOS DeviceSupport/18.1 (22B83)", 30), ("iOS DeviceSupport/.hidden", 1),
                                ("watchOS DeviceSupport/27.0 (24R364) universal", 50), ("watchOS DeviceSupport/11.5 (22T572) universal", 400)] {
            let folder = xcode.appending(path: path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-daysAgo * 86_400)],
                                                  ofItemAtPath: folder.path(percentEncoded: false))
        }
        // Newer than every version, but not a version.
        try Data("x".utf8).write(to: xcode.appending(path: "iOS DeviceSupport/notes.txt"))
        let items = DeveloperScanner.deviceSupport(in: xcode, xcodeIsRunning: false, now: .now)
        #expect(items.count == 9)
        #expect(Set(items.filter(\.isKeptBySmartClean).map(\.name))
                == ["iOS · iPhone17,3 27.2.1 (24B156)", "iOS · iPhone18,2 26.1 (23B85)", "iOS · 26.0 (23A341)",
                    "watchOS · 27.0 (24R364) universal"])
        #expect(Set(items.filter(\.isSmartCleanable).map(\.name))
                == ["iOS · iPhone17,3 27.0 (24A437)", "iOS · iPhone15,2 18.0 (22A3354)", "iOS · 17.2 (21C62)", "iOS · 18.1 (22B83)",
                    "watchOS · 11.5 (22T572) universal"])
        #expect(items.allSatisfy { $0.canDelete })
    }

    /// Without a real bundle ID there's nothing to match ~/Library folders against.
    @Test func appWithoutBundleIDHasNoLeftovers() {
        let app = URL(filePath: "/Applications/Some.app")
        #expect(LibraryScanner.leftovers(ofApp: "", at: app).isEmpty)
        #expect(LibraryScanner.leftovers(ofApp: "Caches", at: app).isEmpty)
    }

    /// A deleted app's data written to last week reads as recent, even though the folder itself is old.
    @Test(arguments: [(2.0, true), (60.0, false)])
    func orphanedDataIsDatedByItsNewestWrite(_ fileDaysAgo: Double, _ isRecent: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Shubi-orphan-\(UUID().uuidString)/com.gone.app")
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: folder.appending(path: "Data"), withIntermediateDirectories: true)
        let file = folder.appending(path: "Data/store.json")
        try Data("{}".utf8).write(to: file)
        func age(_ url: URL, days: Double) throws {
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path(percentEncoded: false))
        }
        try age(file, days: fileDaysAgo)
        try age(folder.appending(path: "Data"), days: 90)
        try age(folder, days: 90)
        let item = try #require(LibraryScanner.orphanedDataItem(folder, in: "Application Support"))
        let title = ItemFacts.risk(for: item, facts: []).title
        #expect(title == (isRecent ? String(localized: "최근 30일 안에 바뀐 파일이 있어요") : String(localized: "삭제된 앱이 남긴 데이터예요")))
    }

    /// A password manager's data stays when the app goes; its cache still goes with it.
    @Test func credentialDataIsNotALeftover() throws {
        let bundleID = "com.shubitests.keepass-\(UUID().uuidString)"
        let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
        let data = library.appending(path: "Application Support/\(bundleID)"), cache = library.appending(path: "Caches/\(bundleID)")
        defer { [data, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        for folder in [data, cache] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let leftovers = LibraryScanner.leftovers(ofApp: bundleID, at: URL(filePath: "/Applications/KeePass.app"))
        #expect(leftovers.map { $0.path(percentEncoded: false) } == [cache.path(percentEncoded: false)])
    }

    /// A name two different apps answer to can't pin a data folder on either; two copies of one app still can.
    @Test func sharedNamesHaveNoOwner() {
        let a = URL(filePath: "/Applications/A.app"), b = URL(filePath: "/Applications/B.app"), a2 = URL(filePath: "/Users/x/Applications/A.app")
        let owners = LibraryScanner.uniqueOwners([
            (a, "com.a.app", ["A", "Electron"]),
            (b, "com.b.app", ["B", "Electron"]),
            (a2, "com.a.app", ["A"]),
        ])
        #expect(owners["a"] != nil)
        #expect(owners["b"] == b)
        #expect(owners["electron"] == nil)
    }

    @Test func helperFoldersMatchTheirParentApp() {
        #expect(LibraryScanner.owningApp(of: "com.apple.calculator.helper") != nil)
        #expect(LibraryScanner.owningApp(of: "com.surely.not.installed.zzz") == nil)
    }

    @Test func processOutputIsReturned() throws {
        #expect(try runProcess("/bin/echo", ["hi"], timeout: 5) == Data("hi\n".utf8))
    }

    @Test func failingProcessThrowsItsError() {
        #expect(throws: CommandError.self) { try runProcess("/bin/zsh", ["-c", "echo broken >&2; exit 1"], timeout: 5) }
    }

    @Test func runtimeNamesAreReadable() {
        #expect(DeveloperScanner.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-26-4") == "iOS 26.4")
        #expect(DeveloperScanner.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-11-2") == "watchOS 11.2")
    }

    /// simctl removes a cache only by its installed runtime's identifier; another build's or a removed runtime's isn't offered.
    @Test func dyldCachesBelongToInstalledRuntimes() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Shubi-dyld-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["com.apple.CoreSimulator.SimRuntime.iOS-26-4.23E244", "com.apple.CoreSimulator.SimRuntime.iOS-26-4.23E100",
                     "com.apple.CoreSimulator.SimRuntime.iOS-17-0.21A328", "inc"] {
            try FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true)
        }
        let caches = DeveloperScanner.dyldCaches(in: root, installed: [("com.apple.CoreSimulator.SimRuntime.iOS-26-4", "23E244")])
        #expect(caches.map(\.folder.lastPathComponent) == ["com.apple.CoreSimulator.SimRuntime.iOS-26-4.23E244"])
        #expect(caches.map(\.runtime) == ["com.apple.CoreSimulator.SimRuntime.iOS-26-4"])

        // Removing by identifier could take the other build's cache.
        #expect(DeveloperScanner.dyldCaches(in: root, installed: [("com.apple.CoreSimulator.SimRuntime.iOS-26-4", "23E244"),
                                                                   ("com.apple.CoreSimulator.SimRuntime.iOS-26-4", "23E100")]).isEmpty)
    }

    @Test(arguments: [("com.apple.CoreSimulator.SimRuntime.iOS-26-4", true), ("com.apple.CoreSimulator.SimRuntime.iOS-26", false),
                      ("com.apple.CoreSimulator.SimRuntime.iOS-26-4-1", false)])
    func cacheIsMappedOnlyByItsOwnRuntime(_ booted: String, _ expected: Bool) {
        let cache = URL(filePath: "/Library/Developer/CoreSimulator/Caches/dyld/26A428/com.apple.CoreSimulator.SimRuntime.iOS-26-4.23E244")
        #expect(DeveloperScanner.isMapped(cache, runtimesInUse: [booted]) == expected)
    }

    @Test(arguments: [("Booted", true), ("Booting", true), ("Shutting Down", true), (nil, true), ("Shutdown", false)])
    func onlyAShutDownDeviceFreesItsCache(_ state: String?, _ expected: Bool) {
        #expect(DeveloperScanner.isRunning(state: state) == expected)
    }

    /// A device can be unavailable while its runtime is still installed; only a removed runtime makes it orphaned.
    @Test(arguments: [("com.apple.CoreSimulator.SimRuntime.iOS-18-0", true), ("com.apple.CoreSimulator.SimRuntime.iOS-26-2", false)])
    func simulatorIsOrphanedOnlyWhenItsRuntimeIsGone(_ runtime: String, _ expected: Bool) {
        let installed: Set<String> = ["com.apple.CoreSimulator.SimRuntime.iOS-26-2", "com.apple.CoreSimulator.SimRuntime.watchOS-11-2"]
        #expect(DeveloperScanner.isOrphaned(runtime: runtime, installedRuntimes: installed) == expected)
    }

    /// Otherwise the same folder is listed, counted and smart-cleaned as both a browser cache and an app cache.
    @Test func detectedBrowserCacheFoldersAreCovered() {
        let browsers = BrowserScanner.browsers(installed: ["com.example.newbrowser": URL(filePath: "/Applications/New Browser.app")])
        let covered = BrowserScanner.cacheFolderNames(of: browsers)
        #expect(covered.isSuperset(of: ["New Browser", "com.example.newbrowser", "Google", "com.google.Chrome"]))
    }
}

struct OrphanDetectionTests {
    let installed: Set<String> = ["us.zoom.xos", "com.charliemonroe.Downie-4", "com.openai.codex", "com.google.antigravity"]

    @Test(arguments: [
        "zoom.us",                                     // product name, not a bundle ID
        "io.branch",                                   // SDK name
        "com.charliemonroe.Downie-4-Downie-Extension", // extension joined with "-"
        "com.google.antigravity.ShipIt",               // helper joined with "."
        "com.openai.chat",                             // same vendor as an installed app
    ])
    func liveOrUnknownFoldersAreNotOrphaned(_ name: String) {
        #expect(!LibraryScanner.isOrphaned(name, installed: installed))
    }

    @Test func uninstalledVendorIsOrphaned() {
        #expect(LibraryScanner.isOrphaned("com.spotify.client", installed: installed))
    }

    /// Spotlight returns nothing while it reindexes or when indexing is off.
    @Test func unknownInstallListOrphansNothing() {
        #expect(!LibraryScanner.isOrphaned("com.spotify.client", installed: []))
    }
}

struct FileSizeTests {
    /// Final Cut, Parallels and UTM may be uninstalled, so macOS no longer knows their folders are packages.
    @Test(arguments: ["Movie.app/Contents", "Project.fcpbundle/Media", "Windows.pvm", "Linux.utm/Data", "Win.vmwarevm"])
    func filesInsidePackagesAreNotLoose(_ package: String) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Shubi-pkg-\(UUID().uuidString)")
        let inside = root.appending(path: "\(package)/clip.mov")
        let loose = root.appending(path: "Movies/clip.mov")
        defer { try? FileManager.default.removeItem(at: root) }
        for file in [inside, loose] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: 1).write(to: file)
        }
        #expect(!SpotlightScanner.isLooseFile(inside))
        #expect(SpotlightScanner.isLooseFile(loose))
    }

    @Test func fileSizeIsItsAllocatedSize() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "Shubi-size-\(UUID().uuidString)")
        try Data(count: 100_000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(allocatedSize(of: file) >= 100_000)
    }
}
