import Foundation
import Testing
@testable import Shubi

struct SmartCleanTests {
    @Test(arguments: [ScanItem.Kind.browserCache, .cache, .derivedData, .deviceSupport, .packageCache])
    func rebuiltDataIsIncluded(_ kind: ScanItem.Kind) {
        #expect(item(kind).isSmartCleanable)
    }

    @Test func uninstalledAppCacheIsIncluded() {
        #expect(item(.cache, isOrphaned: true).isSmartCleanable)
    }

    /// Nothing can say whether an unidentified app is using its cache right now.
    @Test func cacheOfUnknownOwnerIsExcluded() {
        #expect(!item(.cache, isOwnerUnknown: true).isSmartCleanable)
    }

    @Test(arguments: [ScanItem.Kind.browserCache, .cache, .previews, .testDevices, .derivedData, .deviceSupport])
    func runningItemIsExcluded(_ kind: ScanItem.Kind) {
        #expect(!item(kind, isRunning: true).isSmartCleanable)
    }

    /// Commands skip the trash, and `brew cleanup --prune=all` also uninstalls old versions.
    @Test(arguments: [
        (ScanItem.Kind.packageCache, "brew cleanup --prune=all"),
        (.packageCache, "npm cache clean --force"),
    ])
    func commandItemIsExcluded(_ kind: ScanItem.Kind, _ command: String) {
        #expect(!item(kind, command: command).isSmartCleanable)
    }

    @Test(arguments: [
        ("Some.app", ScanItem.Kind.app),
        ("졸업논문_최종.docx", .document),
        ("Figma.dmg", .largeFile),
        ("com.gone.app", .appData),
        ("iOS 17.2", .runtime),
        // Rebuilt, but only by minutes of work when its simulator next boots.
        ("iOS 26.4 dyld", .runtimeCache),
        // Rebuilt, but XcodeBuildMCP still runs the app it built after xcodebuild exits.
        ("Shubi · XcodeBuildMCP", .mcpBuild),
        ("Shubi 1.0.xcarchive", .archive),
        ("zoom.us", .log),
        // Even a verified AI cache: it sits next to the user's conversations.
        ("cache", .aiData(AIEntry(tool: .codex, category: .cache, isVerified: true))),
    ])
    func userFilesAndRuntimesAreExcluded(_ name: String, _ kind: ScanItem.Kind) {
        #expect(!item(kind, name: name, isOrphaned: kind == .appData).isSmartCleanable)
    }

    /// Xcode recreates preview devices and parallel test clones, so their delete commands are the only commands smart clean runs.
    @Test(arguments: [(ScanItem.Kind.previews, "xcrun simctl --set previews delete all"), (.testDevices, "xcrun simctl --set testing delete all")])
    func recreatedDeviceSetsAreIncluded(_ kind: ScanItem.Kind, _ command: String) {
        #expect(item(kind, command: command).isSmartCleanable)
    }

    /// A simulator whose runtime is gone still holds the apps and data put on it; it only can't run until the runtime is back.
    @Test(arguments: [true, false])
    func simulatorsAreNeverIncluded(_ isOrphaned: Bool) {
        #expect(!item(.simulator, isOrphaned: isOrphaned, command: "xcrun simctl delete 'UDID'").isSmartCleanable)
    }

    /// Smart Clean keeps each device model's recent symbols, but the user may still delete them.
    @Test func itemKeptBySmartCleanStaysDeletable() {
        let symbols = ScanItem(url: URL(filePath: "/tmp/iPhone 26.1"), name: "iOS · iPhone 26.1", size: 1, lastUsed: nil,
                               kind: .deviceSupport, isKeptBySmartClean: true)
        #expect(!symbols.isSmartCleanable)
        #expect(symbols.canDelete)
    }

    /// Downloaded models sit among caches but don't come back, even when the app that keeps them is known.
    @Test(arguments: [".cache/huggingface", ".cache/lm-studio", "Library/Caches/llama.cpp"])
    func modelStoreIsListedOnly(_ path: String) {
        let store = ScanItem(url: FileManager.default.homeDirectoryForCurrentUser.appending(path: path), name: "models", size: 1,
                             lastUsed: nil, kind: .cache)
        #expect(store.isReviewOnly)
        #expect(!store.canDelete)
        #expect(!store.isSmartCleanable)
    }

    /// Poetry's cache folder still goes; only the environments inside it are left out of its contents.
    @Test func cacheHoldingAnEnvironmentIsStillCleaned() {
        let poetry = ScanItem(url: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/pypoetry"), name: "pypoetry",
                              size: 1, lastUsed: nil, kind: .cache)
        #expect(!poetry.isReviewOnly)
        #expect(poetry.isSmartCleanable)
    }

    private func item(_ kind: ScanItem.Kind, name: String = "item", isRunning: Bool = false, isOrphaned: Bool = false,
                      isOwnerUnknown: Bool = false, command: String? = nil) -> ScanItem {
        ScanItem(url: URL(filePath: "/tmp/\(name)"), name: name, size: 1, lastUsed: nil, kind: kind,
                 isRunning: isRunning, isOrphaned: isOrphaned, isOwnerUnknown: isOwnerUnknown, command: command)
    }
}
