import Foundation
@testable import Retrospect
import Testing

/// ATT.1: no sample type compiles into Release. The sandbox fence (SandboxFenceTests) keeps the launcher
/// and the lab out of Release; this suite does the same for the sample data, which until ATT.1 shipped
/// as "sample seams" (SandboxFenceTests.shippedSampleSeams). It reads the source like the fence, so
/// Debug-only CI catches what only a Release build would:
/// (a) every sample file (name starting `Sample`, under a `/Sample/` folder, or `JournalScenario.swift`)
///     opens with `#if DEBUG` as its first line after the header comment and the imports, and has
///     nothing but imports outside it;
/// (b) release code (outside `#if DEBUG`) in any other file names no `Sample…` or `…Scenario` type
///     (the scenario enums ATT.1 moved under `#if DEBUG` with their sample files: `JournalScenario`,
///     `Flows.FirstEpisodeScenario`, `Flows.PlaybackScenario`, `SignInScenario`…) unless that type is
///     itself declared in release code (`SampleInvite`, `SampleSignInTap`, `InviteScenario`: the invite
///     screen's own, not sample data). The sandbox (`*+Launcher.swift`, `Sandbox/`, the lab) and
///     `Features/Flow/Sample*` are debug-only already and are not scanned.
@Suite(.timeLimit(.minutes(1)))
struct ReleaseSurfaceTests {
    typealias Scan = ReleaseRouteTableTests
    typealias Fence = SandboxFenceTests

    /// A sample-data file: paths relative to the app root.
    static func isSampleFile(_ path: String) -> Bool {
        let file = (path as NSString).lastPathComponent
        return file.hasPrefix("Sample") || path.contains("/Sample/") || file == "JournalScenario.swift"
    }

    /// Files rule (b) does not scan: the sample files themselves, the sandbox, and the Flow samples.
    static func isExemptFromNaming(_ path: String) -> Bool {
        isSampleFile(path) || Fence.isSandbox(path) || path.hasPrefix("Features/Flow/Sample")
    }

    /// The first line that is neither blank, a comment nor an import (comments blanked like the fence does).
    static func firstCodeLine(_ text: String) -> String? {
        for line in Scan.stripped(text).split(separator: "\n", omittingEmptySubsequences: false) {
            let code = line.trimmingCharacters(in: .whitespaces)
            if code.isEmpty || code.hasPrefix("import ") || code.hasPrefix("@testable import ") { continue }
            return code
        }
        return nil
    }

    /// Rule (a) for one file: the guard opens it and nothing but imports sits outside.
    static func isGuardedSample(_ text: String) -> Bool {
        firstCodeLine(text) == "#if DEBUG" && Fence.isWhollyDebug(text)
    }

    /// Every `Sample…` or `…Scenario` identifier the release code of `text` uses, with its line (1-based).
    /// A qualified use (`Flows.PlaybackScenario`) yields the type's own name, which is what `declaredTypes`
    /// (nested) collects.
    static func sampleNames(inRelease text: String) -> [(name: String, line: Int)] {
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\w)(?:Sample[A-Z]\w*|[A-Z]\w*Scenario)(?!\w)"#) else { return [] }
        var found: [(String, Int)] = []
        for (offset, line) in Fence.releaseCode(text).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(line)
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let range = Range(match.range, in: line) else { continue }
                found.append((String(line[range]), offset + 1))
            }
        }
        return found
    }

    @Test("every sample file is wholly inside #if DEBUG, opened by it")
    func sampleFilesAreGuarded() {
        let files = Scan.swiftFiles(in: Scan.appRoot).filter { Self.isSampleFile($0.path) }
        #expect(files.count >= 30, "only \(files.count) sample files found")
        #expect(files.contains { $0.path == "Features/Journal/Sample/JournalScenario.swift" })
        #expect(files.contains { $0.path == "Features/FirstRun/Sample/SampleGettingReady.swift" })
        let unguarded = files.filter { !Self.isGuardedSample($0.text) }.map(\.path).sorted()
        #expect(unguarded.isEmpty, "sample files not opened by #if DEBUG (or with code outside it):\n\(unguarded.joined(separator: "\n"))")
    }

    @Test("release code names no sample type")
    func releaseNamesNoSampleType() {
        let files = Scan.swiftFiles(in: Scan.appRoot)
        #expect(files.count > 100, "only \(files.count) Swift files found")
        let scanned = files.filter { !Self.isExemptFromNaming($0.path) }
        #expect(scanned.contains { $0.path == "Features/Settings/SettingsDestinations+Trust.swift" })
        // a Sample-named type declared by release code itself is not sample data (the invite screen's tap)
        let shipped = scanned.reduce(into: Set<String>()) { $0.formUnion(Scan.declaredTypes(in: Fence.releaseCode($1.text), nested: true)) }
        var uses: [String] = []
        for file in scanned {
            uses += Self.sampleNames(inRelease: file.text).filter { !shipped.contains($0.name) }.map { "\(file.path):\($0.line) names \($0.name)" }
        }
        #expect(uses.isEmpty, "release code names a sample type (a Release build would not compile, or would ship it):\n\(uses.joined(separator: "\n"))")
    }

    @Test("a debug-only scenario enum named in release code is seen, nested or not; a release-declared one is not sample data")
    func scenarioNamesAreSeen() {
        // the enums ATT.1 moved under #if DEBUG: top-level and nested (qualified) uses, with their lines
        let names = Self.sampleNames(inRelease: "let j = JournalScenario.full\nlet e = Flows.FirstEpisodeScenario.becomesReady\n#if DEBUG\nlet d = SignInScenario.ready\n#endif\nlet p: Flows.PlaybackScenario = .briefPaused")
        #expect(names.map(\.name) == ["JournalScenario", "FirstEpisodeScenario", "PlaybackScenario"])
        #expect(names.map(\.line) == [1, 2, 6])
        // `scenario` the word, a lowercase start, or a longer identifier is not a scenario type
        #expect(Self.sampleNames(inRelease: "let scenario = s; ScenarioPicker(); let k = journalScenario; MyScenarioKind.a").isEmpty)
        // the real tree: the invite screen's own InviteScenario is declared in release code (not sample
        // data), while the moved enums are declared only inside #if DEBUG, nested or not
        let files = Scan.swiftFiles(in: Scan.appRoot)
        let shipped = files.filter { !Self.isExemptFromNaming($0.path) }
            .reduce(into: Set<String>()) { $0.formUnion(Scan.declaredTypes(in: Fence.releaseCode($1.text), nested: true)) }
        #expect(shipped.contains("InviteScenario") && shipped.contains("SampleSignInTap"))
        let sampleDeclared = files.filter { Self.isSampleFile($0.path) }
            .reduce(into: Set<String>()) { $0.formUnion(Scan.declaredTypes(in: $1.text, nested: true)) }
        for name in ["JournalScenario", "FirstEpisodeScenario", "PlaybackScenario", "SignInScenario", "FirstRunScenario", "GettingReadyScenario", "PrivacyScenario"] {
            #expect(sampleDeclared.contains(name) && !shipped.contains(name), "\(name) should be declared by a sample file, inside #if DEBUG only")
        }
    }

    @Test("the surface check itself works")
    func surfaceCheckWorks() {
        // (a) the guard must be the first code line, and the whole file inside it
        #expect(Self.isGuardedSample("//\n//  SampleX.swift\n//\nimport Foundation\nimport Observation\n\n#if DEBUG\nenum SampleX {}\n#endif\n"))
        #expect(Self.isGuardedSample("#if DEBUG\nimport Foundation\nenum SampleX {}\n#endif"))
        #expect(Self.isGuardedSample("// Sample data is sandbox only.\n#if DEBUG\nenum SampleX {}\n#endif\n"))
        #expect(!Self.isGuardedSample("import Foundation\nenum SampleX {}"))
        #expect(!Self.isGuardedSample("import Foundation\nenum SampleX {}\n#if DEBUG\n#Preview { Text(\"x\") }\n#endif"))
        #expect(!Self.isGuardedSample("import Foundation\n#if DEBUG\nenum SampleX {}\n#endif\nenum Leak {}"))
        #expect(!Self.isGuardedSample("#if DEBUG || targetEnvironment(simulator)\nenum SampleX {}\n#endif"))
        #expect(Self.firstCodeLine("// a\n/* b */\nimport X\n\n#if DEBUG\n") == "#if DEBUG")
        // (b) a use in release code is seen, with its line; inside #if DEBUG, in a comment or a string it is not
        let names = Self.sampleNames(inRelease: "let a = 1\nlet f = SampleFlow(unsent: 0) // SampleComment\nlet s = \"SampleString\"\n#if DEBUG\nlet g = SampleOther()\n#endif\nlet t = SampleTranscript.tease")
        #expect(names.map(\.name) == ["SampleFlow", "SampleTranscript"])
        #expect(names.map(\.line) == [2, 7])
        #expect(Self.sampleNames(inRelease: "let j = JournalScenario.full").map(\.name) == ["JournalScenario"])
        // HealthKit's and CoreMedia's `…Sample…` names, and `Sample` alone, are not sample types
        #expect(Self.sampleNames(inRelease: "HKSampleQuery(sampleType: t); CMSampleBufferCreate(); toSampleBuffer(); let s: Sample").isEmpty)
        // files and exemptions
        #expect(Self.isSampleFile("Features/Account/SampleSignOutFlow.swift") && Self.isSampleFile("Features/Journal/Sample/JournalScenario.swift"))
        #expect(Self.isSampleFile("Features/Podcasts/Player/SampleEpisodeTranscript.swift") && Self.isSampleFile("Features/You/Sample/Any.swift"))
        #expect(!Self.isSampleFile("Features/Invite/InviteScenario.swift") && !Self.isSampleFile("Features/Settings/SettingsDestinations+Trust.swift"))
        #expect(Self.isExemptFromNaming("Features/Flow/SampleFlowHost.swift") && Self.isExemptFromNaming("Sandbox/Demo/DemoModel.swift"))
        #expect(Self.isExemptFromNaming("Features/SignIn/SignInScreens+Launcher.swift") && Self.isExemptFromNaming("DesignSystemV2/RLabPages.swift"))
        #expect(!Self.isExemptFromNaming("Features/Invite/InviteScreen.swift") && !Self.isExemptFromNaming("Features/Player/PlayerSheet.swift"))
    }
}
