import Foundation
import Testing
@testable import Shubi

struct ItemFactsTests {
    let calculator = ScanItem(url: URL(filePath: "/System/Applications/Calculator.app"), name: "Calculator",
                              size: 1_000, lastUsed: Calendar.current.date(byAdding: .day, value: -10, to: .now), kind: .app)

    @Test func appFactsComeFromTheBundle() async {
        let facts = await ItemFacts.facts(for: calculator)
        #expect(facts.contains { $0.signal == .bundleID("com.apple.calculator") })
        #expect(facts.contains { $0.signal == .fromAppStore(false) })
        let lastUsed = calculator.lastUsed!.formatted(date: .abbreviated, time: .omitted)
        #expect(facts.contains { $0.value == String(localized: "\(lastUsed) (\(10)일 전)") })
    }

    @Test func orphanedCacheIsSafe() {
        let cache = ScanItem(url: URL(filePath: "/tmp/Comet"), name: "Comet", size: 1, lastUsed: nil, kind: .browserCache, isOrphaned: true)
        let risk = ItemFacts.risk(for: cache, facts: [])
        #expect(risk.level == .safe)
        #expect(risk.title == String(localized: "앱이 이미 삭제된 캐시예요"))
    }

    @Test func managementAppIsRisky() {
        let app = ScanItem(url: URL(filePath: "/Applications/Self Service.app"), name: "Self Service", size: 1, lastUsed: nil, kind: .app)
        #expect(ItemFacts.risk(for: app, facts: [signal(.bundleID("com.jamfsoftware.selfservice.mac"))]).level == .risky)
    }

    @Test(arguments: [
        ([Fact.Signal.fromAppStore(true)], DeletionRisk.Level.safe),
        ([.fromAppStore(false)], .caution),
        ([.fromAppStore(true), .systemComponents(hasExtensions: false)], .caution),
        ([.fromAppStore(false), .systemComponents(hasExtensions: true)], .risky),
    ])
    func appVerdicts(_ signals: [Fact.Signal], _ expected: DeletionRisk.Level) {
        let app = ScanItem(url: URL(filePath: "/Applications/Some.app"), name: "Some", size: 1, lastUsed: nil, kind: .app)
        #expect(ItemFacts.risk(for: app, facts: signals.map(signal)).level == expected)
    }

    @Test(arguments: [
        ("Figma.dmg", [Fact.Signal](), DeletionRisk.Level.safe),
        ("lecture.mp4", [.downloadSource("https://example.com/lecture.mp4")], .safe),
        ("졸업논문_최종.docx", [], .caution),
        ("Figma.dmg", [.inICloud], .caution),
    ])
    func fileVerdicts(_ name: String, _ signals: [Fact.Signal], _ expected: DeletionRisk.Level) {
        let file = ScanItem(url: URL(filePath: "/tmp/\(name)"), name: name, size: 1, lastUsed: nil, kind: .document)
        #expect(ItemFacts.risk(for: file, facts: signals.map(signal)).level == expected)
    }

    @Test(arguments: [(0, DeletionRisk.Level.safe), (3, .caution)])
    func runtimeVerdictDependsOnSimulatorsUsingIt(_ users: Int, _ expected: DeletionRisk.Level) {
        let runtime = ScanItem(url: URL(filePath: "/tmp/rt.dmg"), name: "iOS 17.2", size: 1, lastUsed: nil, kind: .runtime)
        #expect(ItemFacts.risk(for: runtime, facts: [signal(.simulatorsUsingRuntime(users))]).level == expected)
    }

    /// Verdicts read only the signal, so the label and value text (localized at runtime) don't matter here.
    private func signal(_ signal: Fact.Signal) -> Fact { Fact(label: "", value: "", signal: signal) }

    /// A missing runtime doesn't make the apps and data on the simulator worthless.
    @Test func unavailableSimulatorNeedsCaution() {
        let sim = ScanItem(url: URL(filePath: "/tmp/sim"), name: "iPhone", size: 1, lastUsed: nil, kind: .simulator, isOrphaned: true)
        #expect(ItemFacts.risk(for: sim, facts: []).level == .caution)
    }

    /// `brew cleanup --prune=all` also uninstalls older versions of installed formulae.
    @Test func homebrewCleanupNeedsCaution() {
        let brew = ScanItem(url: URL(filePath: "/tmp/Homebrew"), name: "Homebrew", size: 1, lastUsed: nil, kind: .packageCache,
                            command: "brew cleanup --prune=all")
        #expect(ItemFacts.risk(for: brew, facts: []).level == .caution)
    }

    @Test(arguments: [
        AIEntry(tool: nil, category: .conversation, isVerified: false),
        AIEntry(tool: .claudeApp, category: .toolData, isVerified: false),
        AIEntry(tool: .aside, category: .cache, isVerified: false),
    ])
    func reviewOnlyAIDataSaysShubiWontDeleteIt(_ entry: AIEntry) {
        let risk = ItemFactsTests.risk(of: entry)
        #expect(risk.level == .caution)
        #expect(risk.title == String(localized: "Shubi는 이 항목을 지우지 않아요"))
    }

    /// Deleting a Codex rollout leaves its row in Codex's own index.
    @Test func codexConversationMentionsItsIndex() {
        let caveat = String(localized: "Codex 대화 목록에는 이름이 남을 수 있어요.")
        #expect(Self.risk(of: AIEntry(tool: .codex, category: .conversation, isVerified: true)).reason.contains(caveat))
        #expect(!Self.risk(of: AIEntry(tool: .claudeCode, category: .conversation, isVerified: true)).reason.contains(caveat))
    }

    @Test func aiVerdictsFollowWhatTheFileHolds() {
        #expect(Self.risk(of: AIEntry(tool: .codex, category: .cache, isVerified: true)).level == .safe)
        #expect(Self.risk(of: AIEntry(tool: .t3Code, category: .log, isVerified: true)).level == .safe)
        #expect(Self.risk(of: AIEntry(tool: .codex, category: .output, isVerified: true)).level == .caution)
        let leftover = Self.risk(of: AIEntry(tool: .antigravity, category: .conversation, isVerified: true), isOrphaned: true)
        #expect(leftover.level == .caution)
        #expect(leftover.title == String(localized: "삭제된 도구의 대화 기록이에요"))
    }

    private static func risk(of entry: AIEntry, isOrphaned: Bool = false) -> DeletionRisk {
        let item = ScanItem(url: URL(filePath: "/tmp/ai"), name: "ai", size: 1, lastUsed: nil, kind: .aiData(entry), isOrphaned: isOrphaned)
        return ItemFacts.risk(for: item, facts: [])
    }

    /// A deleted password manager's data may hold the only copy of a vault; models among caches don't come back.
    @Test(arguments: [
        ("Library/Application Support/com.bitwarden.desktop", ScanItem.Kind.appData, true),
        ("Library/Containers/com.agilebits.onepassword7", .appData, true),
        (".cache/huggingface", .cache, false),
        ("Library/Caches/pypoetry/virtualenvs", .cache, false),
    ])
    func keptItemSaysShubiWontDeleteIt(_ path: String, _ kind: ScanItem.Kind, _ holdsCredentials: Bool) {
        let item = ScanItem(url: FileManager.default.homeDirectoryForCurrentUser.appending(path: path), name: "x", size: 1,
                            lastUsed: nil, kind: kind, isOrphaned: kind == .appData)
        let risk = ItemFacts.risk(for: item, facts: [])
        #expect(risk.level == .caution)
        #expect(risk.title == String(localized: "Shubi는 이 항목을 지우지 않아요"))
        #expect(risk.reason == (holdsCredentials
            ? String(localized: "비밀번호나 키가 들어 있을 수 있어서 보여 주기만 해요. 필요 없다면 Finder에서 직접 확인하세요.")
            : String(localized: "캐시 폴더에 있지만 저절로 다시 생기지 않는 가상 환경이나 내려받은 모델이에요. 필요 없다면 Finder에서 직접 확인하세요.")))
    }

    @Test(arguments: [true, false])
    func deviceSupportSaysWhetherSmartCleanKeepsIt(_ isKept: Bool) {
        let symbols = ScanItem(url: URL(filePath: "/tmp/iPhone 26.1"), name: "iOS · iPhone 26.1", size: 1, lastUsed: nil,
                               kind: .deviceSupport, isKeptBySmartClean: isKept)
        let risk = ItemFacts.risk(for: symbols, facts: [])
        #expect(risk.level == .safe)
        #expect(risk.reason == (isKept
            ? String(localized: "실제 기기 디버깅용 심볼이에요. 스마트 정리는 기기 모델마다 가장 최근 버전을 처음 연결한 뒤 90일 동안 남겨요. 직접 지울 수는 있어요.")
            : String(localized: "실제 기기 디버깅용 심볼이에요. 이 버전의 기기를 다시 연결하면 몇 분 동안 다시 준비해요.")))
    }

    /// Data a deleted app wrote to within 30 days may still be in use, so the verdict says so.
    @Test(arguments: [(2.0, "최근 30일 안에 바뀐 파일이 있어요"), (60, "삭제된 앱이 남긴 데이터예요")])
    func orphanedAppDataTellsARecentChange(_ daysAgo: Double, _ title: String) {
        let data = ScanItem(url: URL(filePath: "/tmp/com.gone.app"), name: "com.gone.app", size: 1,
                            lastUsed: .now.addingTimeInterval(-daysAgo * 86_400), kind: .appData, isOrphaned: true)
        let risk = ItemFacts.risk(for: data, facts: [])
        #expect(risk.level == .caution)
        #expect(risk.title == String(localized: String.LocalizationValue(title)))
    }

    @Test func orphanedAppDataNeedsCaution() {
        let data = ScanItem(url: URL(filePath: "/tmp/com.gone.app"), name: "com.gone.app", size: 1, lastUsed: nil, kind: .appData, isOrphaned: true)
        #expect(ItemFacts.risk(for: data, facts: []).level == .caution)
    }
}
