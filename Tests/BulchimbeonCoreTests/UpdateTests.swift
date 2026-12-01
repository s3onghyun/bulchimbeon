import Foundation
import Testing
@testable import BulchimbeonCore

/// 업데이트 확인: 공유 픽스처 `testdata/engine/update.json` (Go 포트도 같은 파일을 돌린다) 와
/// macOS 설치 쪽 판단. 네트워크는 쓰지 않는다 — 응답은 픽스처의 JSON 이다.
@Suite struct UpdateFixtureTests {
    private static func raw() throws -> [String: Any] {
        let data = try Data(contentsOf: Fixture.directory.appendingPathComponent("update.json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func date(_ v: JSONValue) -> Date? { v.double.map { Date(timeIntervalSince1970: $0) } }

    private static func release(_ v: JSONValue) -> ReleaseInfo? {
        guard let version = v["version"].string.flatMap(AppVersion.init) else { return nil }
        return ReleaseInfo(version: version, criticalBelow: v["criticalBelow"].string.flatMap(AppVersion.init))
    }

    @Test func constants() throws {
        let f = try Fixture.load("update.json")
        #expect(UpdateCheck.interval == f["checkIntervalSeconds"].double)
        #expect(UpdateCheck.maxResponseBytes == f["maxResponseBytes"].int)
        #expect(UpdateCheck.latestReleaseAPI.absoluteString == f["latestReleaseAPI"].string)
    }

    @Test func versions() throws {
        let f = try Fixture.load("update.json")
        for c in f["versions"].array {
            #expect(AppVersion(c["input"].string ?? "")?.description == c["expect"].string, "version: \(c["name"])")
        }
        for c in f["compare"].array {
            let a = try #require(AppVersion(c["a"].string ?? ""), "\(c)")
            let b = try #require(AppVersion(c["b"].string ?? ""), "\(c)")
            let want = c["expect"].int
            #expect((a < b ? -1 : a == b ? 0 : 1) == want, "compare: \(c)")
            #expect((b < a ? -1 : a == b ? 0 : 1) == want.map { -$0 }, "compare reversed: \(c)")
        }
    }

    @Test func releases() throws {
        let f = try Fixture.load("update.json")
        let raw = try #require(try Self.raw()["releases"] as? [[String: Any]])
        for (c, r) in zip(f["releases"].array, raw) {
            let data = if let text = r["text"] as? String { Data(text.utf8) }
                else { try JSONSerialization.data(withJSONObject: try #require(r["json"]), options: [.fragmentsAllowed]) }
            #expect(ReleaseInfo.parse(data) == Self.release(c["expect"]), "release: \(c["name"])")
        }
        // 크기 제한: 지나치게 큰 응답은 읽지 않는다
        let padded = "{\"tag_name\": \"v9.0.0\", \"body\": \"" + String(repeating: "x", count: UpdateCheck.maxResponseBytes) + "\"}"
        #expect(ReleaseInfo.parse(Data(padded.utf8)) == nil)
    }

    @Test func due() throws {
        let f = try Fixture.load("update.json")
        for c in f["due"].array {
            let due = UpdateCheck.isDue(enabled: c["enabled"].bool ?? false, current: AppVersion(c["current"].string ?? ""),
                                        now: try #require(Self.date(c["now"])), lastCheck: Self.date(c["last"]))
            #expect(due == c["expect"].bool, "due: \(c["name"])")
        }
    }

    @Test func offers() throws {
        let f = try Fixture.load("update.json")
        for c in f["offers"].array {
            let offer = UpdateOffer.decide(current: AppVersion(c["current"].string ?? ""), latest: Self.release(c["latest"]),
                                           enabled: c["enabled"].bool ?? false)
            let want = c["expect"]
            #expect(offer?.version.description == want["version"].string, "offer: \(c["name"])")
            #expect(offer?.critical == want["critical"].bool, "offer critical: \(c["name"])")
        }
    }

    @Test func texts() throws {
        let f = try Fixture.load("update.json")
        for c in f["texts"].array {
            let offer = UpdateOffer(version: try #require(AppVersion(c["version"].string ?? "")), critical: c["critical"].bool ?? false)
            for lang in L10n.Language.allCases {
                #expect(offer.menuTitle(lang) == c["menuTitle"][lang.rawValue].string, "menuTitle \(lang): \(c)")
                #expect(offer.summary(lang) == c["summary"][lang.rawValue].string, "summary \(lang): \(c)")
            }
        }
        for lang in L10n.Language.allCases {
            #expect(UpdateOffer.releaseNotesTitle(lang) == f["releaseNotesTitle"][lang.rawValue].string)
        }
    }

    @Test func urlsAndHeaders() throws {
        let f = try Fixture.load("update.json")
        for c in f["urls"].array {
            let v = try #require(AppVersion(c["version"].string ?? ""))
            #expect(ReleaseURLs.page(v).absoluteString == c["releasePage"].string)
            #expect(ReleaseURLs.macZip(v).absoluteString == c["macZip"].string)
            #expect(ReleaseURLs.macChecksum(v).absoluteString == c["macChecksum"].string)
            #expect(UpdateOffer(version: v, critical: false).releaseNotesURL == ReleaseURLs.page(v))
        }
        for c in f["requestHeaders"].array {
            let v = try #require(AppVersion(c["current"].string ?? ""))
            #expect(UpdateCheck.requestHeaders(current: v) == c["expect"].object.compactMapValues(\.string), "headers: \(c)")
        }
    }
}

/// macOS 앱이 Core 에 맡기는 설치 판단 (Homebrew 인지, 체크섬, 새 번들 검증). 리눅스에서도 돈다.
/// 스크립트를 실제로 돌리는 테스트는 자식 프로세스를 `Child` 의 기한 안에서만 기다린다 (LidWatchdogTests 와 같은 까닭).
@Suite(.timeLimit(.minutes(1))) struct UpdateInstallerTests {
    private let v0102 = AppVersion("0.10.2")!

    @Test func homebrewIsDetectedFromTheCaskroomRecord() {
        #expect(UpdateInstaller.method { $0 == "/opt/homebrew/Caskroom/bulchimbeon" } == .homebrew(brew: "/opt/homebrew/bin/brew"))
        #expect(UpdateInstaller.method { $0 == "/usr/local/Caskroom/bulchimbeon" } == .homebrew(brew: "/usr/local/bin/brew"))
        // 다른 cask 만 있으면 직접 설치
        #expect(UpdateInstaller.method { $0 == "/opt/homebrew/Caskroom/other" } == .direct)
        #expect(UpdateInstaller.method { _ in false } == .direct)
    }

    @Test func homebrewScriptIsConstantAndVisible() throws {
        for lang in L10n.Language.allCases {
            let script = try #require(UpdateInstaller.homebrewScript(brew: "/opt/homebrew/bin/brew", pid: 4242, running: v0102, lang: lang))
            #expect(script.hasPrefix("#!/bin/sh\n"))
            #expect(script.contains("'/opt/homebrew/bin/brew' update && '/opt/homebrew/bin/brew' upgrade --cask s3onghyun/tap/bulchimbeon"))
            #expect(script.contains("'/usr/bin/open' -b io.github.s3onghyun.bulchimbeon"))
            #expect(script.contains("rm -f -- \"$0\""))
            // 문구는 작은따옴표로 감싸 셸이 해석하지 않는다
            for line in script.split(separator: "\n") where line.hasPrefix("echo ") {
                #expect(line.hasPrefix("echo '") && line.hasSuffix("'"), "\(line)")
            }
        }
        // brew 경로는 알려진 접두어만
        #expect(UpdateInstaller.homebrewScript(brew: "/tmp/brew", pid: 4242, running: v0102, lang: .en) == nil)
        #expect(UpdateInstaller.homebrewScript(brew: "/opt/homebrew/bin/brew; rm -rf ~", pid: 4242, running: v0102, lang: .en) == nil)
    }

    @Test func homebrewScriptIsValidShell() async throws {
        for lang in L10n.Language.allCases {
            let script = try #require(UpdateInstaller.homebrewScript(brew: "/usr/local/bin/brew", pid: 4242, running: v0102, lang: lang))
            let status = try await Child.run("/bin/sh", ["-n", "-c", script]).status // 문법만 확인하고 실행하지 않는다
            #expect(status == 0, "\(lang)")
        }
    }

    /// 스크립트를 가짜 brew·open 으로 실제로 돌려 본다. brew 는 `upgrade` 결과와 `list --cask --versions` 출력을 흉내 낸다.
    private struct ScriptRun {
        var output: String
        var status: Int32
        var opened: Bool
    }

    private func runHomebrewScript(upgradeStatus: Int32, installed: String, pid: Int32, waitSeconds: Int = 1) async throws -> ScriptRun {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("bulchimbeon-script-\(UUID().uuidString)", isDirectory: true)
        let tools = root.appendingPathComponent("tools", isDirectory: true)
        let scriptDir = root.appendingPathComponent("script", isDirectory: true)
        try fm.createDirectory(at: tools, withIntermediateDirectories: true)
        try fm.createDirectory(at: scriptDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let marker = root.appendingPathComponent("opened")
        let brew = tools.appendingPathComponent("brew")
        let open = tools.appendingPathComponent("open")
        let brewBody = """
        #!/bin/sh
        case "$1" in
        update) exit 0 ;;
        upgrade) exit \(upgradeStatus) ;;
        list) echo 'bulchimbeon \(installed)' ;;
        esac

        """
        try Data(brewBody.utf8).write(to: brew)
        try Data("#!/bin/sh\necho \"$@\" > '\(marker.path)'\n".utf8).write(to: open)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: open.path)

        let script = UpdateInstaller.homebrewScript(brew: brew.path, open: open.path, pid: pid, running: v0102,
                                                    waitSeconds: waitSeconds, lang: .en)
        let file = scriptDir.appendingPathComponent("Bulchimbeon-update.command")
        try Data(script.utf8).write(to: file)

        let run = try await Child.run("/bin/sh", [file.path])
        #expect(!fm.fileExists(atPath: file.path)) // 스스로 지운다
        let opened = (try? String(contentsOf: marker, encoding: .utf8)) ?? ""
        if !opened.isEmpty { #expect(opened == "-b io.github.s3onghyun.bulchimbeon\n") }
        return ScriptRun(output: run.output, status: run.status, opened: !opened.isEmpty)
    }

    private func exitedPID() async throws -> Int32 {
        let child = try Child("/bin/sh", ["-c", "exit 0"])
        try await child.wait()
        return child.pid
    }

    @Test func homebrewScriptReopensOnceTheOldAppHasQuit() async throws {
        let run = try await runHomebrewScript(upgradeStatus: 0, installed: "0.10.3", pid: try await exitedPID())
        #expect(run.status == 0)
        #expect(run.opened)
        #expect(run.output.contains("Done. Reopening Bulchimbeon"))
        #expect(!run.output.contains("still running"))
        #expect(!run.output.contains("has not caught up"))
    }

    @Test func homebrewScriptAsksToReopenWhenTheOldAppIsStillRunning() async throws {
        // 리눅스 Foundation 은 자식의 SIGTERM 을 막아 두므로 SIGKILL 로 끝낸다 (전에는 `sleep 30` 이 끝날 때까지 30초를 기다렸다)
        let alive = try Child("/bin/sleep", ["30"])
        defer { alive.forceKill() }
        let run = try await runHomebrewScript(upgradeStatus: 0, installed: "0.10.3", pid: alive.pid)
        #expect(run.status == 0)
        #expect(!run.opened) // 옛 프로세스를 앞으로 가져오지 않는다
        #expect(run.output.contains("the old Bulchimbeon is still running. Quit Bulchimbeon and open it again."))
        #expect(!run.output.contains("has not caught up"))
        #expect(!run.output.contains("Reopening"))
    }

    @Test func homebrewScriptBlamesTheTapOnlyWhenBrewKeptThisVersion() async throws {
        let run = try await runHomebrewScript(upgradeStatus: 0, installed: "0.10.2", pid: try await exitedPID())
        #expect(run.status == 0)
        #expect(!run.opened)
        #expect(run.output.contains("the tap has not caught up yet"))
        #expect(!run.output.contains("Reopening"))
    }

    @Test func homebrewScriptReportsAFailedUpgrade() async throws {
        let run = try await runHomebrewScript(upgradeStatus: 1, installed: "0.10.2", pid: try await exitedPID())
        #expect(run.status == 1)
        #expect(!run.opened)
        #expect(run.output.contains("Update failed."))
        #expect(run.output.contains("https://github.com/s3onghyun/bulchimbeon/releases/latest"))
        #expect(!run.output.contains("has not caught up"))
    }

    @Test func shellQuoting() {
        #expect(UpdateInstaller.shellQuote("a b") == "'a b'")
        #expect(UpdateInstaller.shellQuote("it's") == "'it'\\''s'")
    }

    @Test func checksumFile() {
        let hex = String(repeating: "ab", count: 32)
        #expect(UpdateInstaller.expectedSHA256(checksumFile: "\(hex)  Bulchimbeon-0.10.2.zip\n", fileName: "Bulchimbeon-0.10.2.zip") == hex)
        #expect(UpdateInstaller.expectedSHA256(checksumFile: "\(hex.uppercased()) *Bulchimbeon-0.10.2.zip", fileName: "Bulchimbeon-0.10.2.zip") == hex)
        #expect(UpdateInstaller.expectedSHA256(checksumFile: "\(hex)  ./Bulchimbeon-0.10.2.zip", fileName: "Bulchimbeon-0.10.2.zip") == hex)
        // 다른 파일의 체크섬, 짧은 값, 빈 파일은 받지 않는다
        #expect(UpdateInstaller.expectedSHA256(checksumFile: "\(hex)  Bulchimbeon-0.10.1.zip", fileName: "Bulchimbeon-0.10.2.zip") == nil)
        #expect(UpdateInstaller.expectedSHA256(checksumFile: "abcd  Bulchimbeon-0.10.2.zip", fileName: "Bulchimbeon-0.10.2.zip") == nil)
        #expect(UpdateInstaller.expectedSHA256(checksumFile: "", fileName: "Bulchimbeon-0.10.2.zip") == nil)
        #expect(UpdateInstaller.expectedSHA256(checksumFile: String(repeating: "zz", count: 32) + "  Bulchimbeon-0.10.2.zip",
                                               fileName: "Bulchimbeon-0.10.2.zip") == nil)
    }

    @Test func checksumComparison() {
        let hex = String(repeating: "0f", count: 32)
        #expect(UpdateInstaller.checksumMatches(expected: hex, actual: Array(repeating: 0x0f, count: 32)))
        #expect(!UpdateInstaller.checksumMatches(expected: hex, actual: Array(repeating: 0x0e, count: 32)))
        #expect(!UpdateInstaller.checksumMatches(expected: hex, actual: []))
    }

    @Test func installLocation() {
        #expect(UpdateInstaller.locationProblem(bundlePath: "/Applications/Bulchimbeon.app", writable: true) == nil)
        #expect(UpdateInstaller.locationProblem(bundlePath: "/Applications/Bulchimbeon.app", writable: false) == .notWritable)
        #expect(UpdateInstaller.locationProblem(
            bundlePath: "/private/var/folders/xy/T/AppTranslocation/1234/d/Bulchimbeon.app", writable: true) == .translocated)
        #expect(UpdateInstaller.locationProblem(bundlePath: "/Users/me/src/bulchimbeon/.build/debug", writable: true) == .notAnApp)
    }

    @Test func zipListingAllowsOnlyTheAppBundle() {
        func problem(_ entries: [(mode: String, name: String)]) -> UpdateInstaller.Failure? {
            UpdateInstaller.zipListingProblem(names: entries.map { $0.name + "\n" }.joined(),
                                              long: entries.map { "\($0.mode)  2.0 unx  1 b- defN 26-Nov-18 10:00 \($0.name)\n" }.joined())
        }
        let good = [("drwxr-xr-x", "Bulchimbeon.app/"), ("-rw-r--r--", "Bulchimbeon.app/Contents/Info.plist"),
                    ("-rw-r--r--", "._Bulchimbeon.app"), ("-rw-r--r--", "Bulchimbeon.app/Contents/a b.txt")]
        #expect(problem(good) == nil)
        for bad in [("-rw-r--r--", "../escape.txt"), ("-rw-r--r--", "/etc/escape"), ("-rw-r--r--", "Bulchimbeon.app/../x"),
                    ("-rw-r--r--", "Bulchimbeon.app//x"), ("-rw-r--r--", "Other.app/x"), ("-rw-r--r--", "Bulchimbeon.app\\..\\x"),
                    ("lrwxrwxrwx", "Bulchimbeon.app/link"), ("-rw-r--r--", "Bulchimbeon.app/Contents/")] {
            #expect(problem(good + [bad]) == .unzip, "\(bad)")
        }
        #expect(problem([]) == .unzip)
        // 목록 두 개의 줄 수가 다르면 거절
        #expect(UpdateInstaller.zipListingProblem(names: "Bulchimbeon.app/\n", long: "") == .unzip)
    }

    /// 실제 zip (python3 로 만든 것) 을 `zipinfo` 로 읽어 검사한다: `..` 항목과 바깥을 가리키는 심볼릭 링크 + 그 링크를
    /// 거쳐 쓰는 항목이 있으면 `.unzip`. 앱은 이 검사를 통과한 zip 만 푼다.
    @Test(.enabled(if: ["/usr/bin/python3", "/usr/bin/zipinfo"].allSatisfy(FileManager.default.isExecutableFile)))
    func realZipWithEscapingEntriesIsRejected() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bulchimbeon-zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = """
        import stat, sys, zipfile
        def add(z, name, data, mode):
            info = zipfile.ZipInfo(name); info.create_system = 3; info.external_attr = mode << 16; z.writestr(info, data)
        for path, evil in ((sys.argv[1], False), (sys.argv[2], True)):
            with zipfile.ZipFile(path, "w") as z:
                add(z, "Bulchimbeon.app/", b"", stat.S_IFDIR | 0o755)
                add(z, "Bulchimbeon.app/Contents/Info.plist", b"<plist/>", stat.S_IFREG | 0o644)
                if evil:
                    add(z, "../escape.txt", b"x", stat.S_IFREG | 0o644)
                    add(z, "Bulchimbeon.app/link", sys.argv[3].encode(), stat.S_IFLNK | 0o777)
                    add(z, "Bulchimbeon.app/link/escape.txt", b"x", stat.S_IFREG | 0o644)
        """
        let good = dir.appendingPathComponent("good.zip"), evil = dir.appendingPathComponent("evil.zip")
        let make = try Child("/usr/bin/python3", ["-I", "-c", script, good.path, evil.path, dir.deletingLastPathComponent().path])
        try await make.wait()
        #expect(make.status == 0)
        func listing(_ zip: URL, _ flag: String) async throws -> String {
            let out = dir.appendingPathComponent("\(zip.lastPathComponent)\(flag).txt")
            let child = try Child("/usr/bin/zipinfo", [flag, zip.path], output: out)
            try await child.wait()
            #expect(child.status == 0)
            return try String(contentsOf: out, encoding: .utf8)
        }
        #expect(UpdateInstaller.zipListingProblem(names: try await listing(good, "-1"), long: try await listing(good, "-s-h-t")) == nil)
        #expect(UpdateInstaller.zipListingProblem(names: try await listing(evil, "-1"), long: try await listing(evil, "-s-h-t")) == .unzip)
    }

    private func signature(id: String? = "io.github.s3onghyun.bulchimbeon", team: String? = nil,
                           hardened: Bool = true, valid: Bool = true) -> UpdateInstaller.Signature {
        UpdateInstaller.Signature(valid: valid, identifier: id, teamIdentifier: team, hardenedRuntime: hardened)
    }

    private func candidate(_ sig: UpdateInstaller.Signature? = nil, bundleID: String? = "io.github.s3onghyun.bulchimbeon",
                           version: String? = "0.10.2") -> UpdateInstaller.Candidate {
        UpdateInstaller.Candidate(signature: sig ?? signature(), bundleIdentifier: bundleID, shortVersion: version)
    }

    @Test func newBundleMustMatchTheRunningApp() {
        let running = signature()
        let ok = candidate()
        #expect(UpdateInstaller.verify(ok, running: running, expected: v0102) == nil)
        #expect(UpdateInstaller.verify(candidate(signature(valid: false)), running: running, expected: v0102) == .signatureInvalid)
        #expect(UpdateInstaller.verify(candidate(signature(id: "com.example.evil")), running: running, expected: v0102) == .identifierMismatch)
        #expect(UpdateInstaller.verify(candidate(signature(id: nil)), running: running, expected: v0102) == .identifierMismatch)
        #expect(UpdateInstaller.verify(candidate(bundleID: "com.example.evil"), running: running, expected: v0102) == .identifierMismatch)
        #expect(UpdateInstaller.verify(candidate(signature(hardened: false)), running: running, expected: v0102) == .notHardened)
        #expect(UpdateInstaller.verify(candidate(version: "0.10.1"), running: running, expected: v0102) == .wrongVersion)
        #expect(UpdateInstaller.verify(candidate(version: nil), running: running, expected: v0102) == .wrongVersion)
        // 팀 ID: 지금은 둘 다 없다 (ad-hoc). 공증 후에는 같은 팀이어야 하고, 서명이 빠진 번들로 내려갈 수 없다
        let notarized = signature(team: "ABCDE12345")
        #expect(UpdateInstaller.verify(candidate(signature(team: "ABCDE12345")), running: notarized, expected: v0102) == nil)
        #expect(UpdateInstaller.verify(candidate(), running: notarized, expected: v0102) == .teamMismatch)
        #expect(UpdateInstaller.verify(candidate(signature(team: "ZZZZZ99999")), running: notarized, expected: v0102) == .teamMismatch)
        #expect(UpdateInstaller.verify(candidate(signature(team: "ABCDE12345")), running: running, expected: v0102) == .teamMismatch)
    }

    @Test func everyFailureAndPhaseHasAMessageInEveryLanguage() {
        let failures: [UpdateInstaller.Failure] = [.translocated, .notWritable, .notAnApp, .download, .checksumMissing,
                                                    .checksumMismatch, .unzip, .signatureInvalid, .identifierMismatch,
                                                    .teamMismatch, .notHardened, .wrongVersion, .replace, .terminal]
        for lang in L10n.Language.allCases {
            for failure in failures {
                #expect(!failure.message(lang).isEmpty, "\(failure) \(lang)")
            }
            #expect(UpdatePhase.idle.menuLine(lang) == nil)
            #expect(UpdatePhase.downloading(0.5).menuLine(lang)?.contains("50%") == true)
            #expect(UpdatePhase.downloading(nil).menuLine(lang) != nil)
            #expect(UpdatePhase.verifying.menuLine(lang) != nil)
            #expect(UpdatePhase.installing.menuLine(lang) != nil)
            #expect(UpdatePhase.failed(.checksumMismatch).menuLine(lang)?.contains(UpdateInstaller.Failure.checksumMismatch.message(lang)) == true)
        }
        #expect(!UpdatePhase.idle.isBusy && UpdatePhase.verifying.isBusy && !UpdatePhase.failed(.download).isBusy)
    }
}
