import Foundation

public struct BatteryStatus: Equatable, Sendable {
    public let percent: Int
    public let onBattery: Bool
    public init(percent: Int, onBattery: Bool) {
        self.percent = percent
        self.onBattery = onBattery
    }
}

public enum BatteryPolicy {
    /// 배터리 사용 중이고 잔량이 기준 이하이면 철수. floor 가 nil 이면 철수하지 않는다.
    public static func shouldRetreat(_ status: BatteryStatus?, floor: Int?) -> Bool {
        guard let status, let floor, status.onBattery else { return false }
        return status.percent <= floor
    }

    /// 철수 예고: 기준보다 이만큼 높을 때부터 한 번 알린다
    public static let warningMargin = 5

    /// 철수 뒤 이 시간 안에 전원이 연결되면 같은 근무를 다시 선다.
    /// 실사용 일지(2026-10-13~11-16): 배터리 철수 7회 중 3회를 15~93초 뒤 충전기를 꽂고 손으로 다시 켰다.
    public static let resumeWindow: TimeInterval = 600

    /// 배터리 사용 중이고 철수 기준 바로 위(기준 초과, 기준 + `warningMargin` 이하)이면 예고. floor 가 nil 이면 예고하지 않는다.
    public static func shouldWarn(_ status: BatteryStatus?, floor: Int?) -> Bool {
        guard let status, let floor, status.onBattery else { return false }
        return status.percent > floor && status.percent <= floor + warningMargin
    }
}

/// 에이전트 근무 모드의 교대 판단.
///
/// - 투입: 지금 실제로 일하는 에이전트가 있을 때만
/// - 교대: 근무 중인데 `quietFor` 가 유예 시간 이상일 때만
///   (`quietFor` = 지금 − max(마지막으로 일하는 걸 본 시각, 에이전트 근무 시작 시각))
/// 실측: Claude Code 는 `caffeinate -t 300` 을 주기적으로 다시 띄워서 그 사이 짧은 공백이 있다.
/// 공백 한 번에 교대했다가 바로 다시 투입하는 깜빡임을 막는다.
public enum AgentWatchPolicy {
    public enum Action: Equatable { case engage, handover, none }

    public static func decide(busyNow: Bool, quietFor: TimeInterval, grace: TimeInterval,
                              onDuty: Bool, lowBattery: Bool) -> Action {
        if busyNow { return !onDuty && !lowBattery ? .engage : .none }
        return onDuty && quietFor >= grace ? .handover : .none
    }

    public static func quietFor(now: Date, lastBusyAt: Date?, watchStartedAt: Date) -> TimeInterval {
        now.timeIntervalSince(max(lastBusyAt ?? watchStartedAt, watchStartedAt))
    }
}

public enum PmsetParser {
    /// `pmset -g` 출력의 `SleepDisabled` 값. 항목이 없으면 false.
    public static func sleepDisabled(_ output: String) -> Bool {
        for line in output.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count >= 2, parts[0] == "SleepDisabled" {
                return parts[1] == "1"
            }
        }
        return false
    }
}

public enum DutyClock {
    /// 경과/남은 시간 표시: 59초 → "0:59", 1시간 5분 3초 → "1:05:03"
    public static func format(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}

/// 앱 재시작 시 저장된 근무 명령을 이어갈지 판단한다.
public enum DutyResume {
    public enum Action: Equatable {
        case none
        case agentWatch
        case firstLaunch         // 새 설치의 첫 실행 → 에이전트 근무를 기본으로 켬
        case timed(until: Date?) // nil = 무기한
        case expired             // 앱이 꺼져 있는 동안 근무 시간이 끝남
    }

    /// 근무 명령으로 허용하는 최대 남은 시간. 이보다 길면 저장값 조작으로 보고 무시한다.
    static let maxRemaining: TimeInterval = 24 * 3600

    /// 한 번이라도 실행된 적이 있으면 남는 키. 앱은 실행할 때마다(v0.1부터) 근무 형태(`dutyMode`)를 저장하므로,
    /// 근무를 끈 사용자는 `dutyOrder` 가 없어도 `dutyMode` 가 남아 첫 실행으로 보지 않는다.
    /// 첫 근무 복귀 전에 앱이 먼저 쓰는 키(`lidEngagedByUs`, 업데이트 확인)는 넣지 않는다.
    static let launchedBeforeKeys: [SettingsKey] = [.dutyOrder, .dutyOrderUntil, .dutyMode, .hasSeenWelcome]

    /// 새 설치의 첫 실행인지. `isStored` 는 그 키에 저장된 값이 있는지 알려 준다.
    public static func isFirstLaunch(isStored: (SettingsKey) -> Bool) -> Bool {
        !launchedBeforeKeys.contains(where: isStored)
    }

    /// `firstLaunch` 는 저장된 근무 명령이 없을 때만 쓴다 — 저장된 선택은 언제나 그대로 따른다.
    public static func decide(stored: String?, until: Double?, now: Date, firstLaunch: Bool = false) -> Action {
        switch stored {
        case nil:
            return firstLaunch ? .firstLaunch : .none
        case "agentWatch":
            return .agentWatch
        case "timed":
            guard let until else { return .timed(until: nil) }
            guard until.isFinite else { return .none }
            let end = Date(timeIntervalSince1970: until)
            if end <= now { return .expired }
            return end.timeIntervalSince(now) <= maxRemaining ? .timed(until: end) : .none
        default:
            return .none
        }
    }

    /// 근무 명령을 `dutyOrder` 에 저장할 값. nil 이면 키를 지운다 (근무 없음).
    public static func stored(_ order: DutyOrder) -> String? {
        switch order {
        case .off: nil
        case .agentWatch: "agentWatch"
        case .timed: "timed"
        }
    }

    /// `dutyOrderUntil` 에 저장할 끝나는 시각 (Unix 초). nil 이면 키를 지운다.
    public static func storedUntil(_ order: DutyOrder) -> Double? {
        guard case .timed(let until?) = order else { return nil }
        return until.timeIntervalSince1970
    }
}

/// "근무 서기" 메뉴에서 어느 시간 항목에 체크할지 정한다.
public enum TimedMenu {
    /// seconds: 항목의 시간(nil = 무기한). picked: 이번 실행에서 마지막으로 고른 시간.
    /// 재시작으로 이어진 시간제 근무는 고른 항목을 알 수 없어 체크하지 않는다.
    public static func isChecked(_ seconds: TimeInterval?, order: DutyOrder, picked: TimeInterval?) -> Bool {
        guard case .timed(let until) = order else { return false }
        return until == nil ? seconds == nil : seconds != nil && seconds == picked
    }
}

/// 맥 발열 단계. 군대 온도지수 단계에 빗댄다.
public enum HeatLevel: Int, Comparable, Sendable {
    case normal = 0  // 정상
    case caution     // 관심 — 조치 없음
    case advisory    // 폭염 주의보 — 경고만
    case alert       // 폭염 경보 — 전투휴식 (근무 중단)

    #if canImport(Darwin)
    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .normal
        case .fair: self = .caution
        case .serious: self = .advisory
        case .critical: self = .alert
        @unknown default: self = .alert // 모르는 단계는 안전한 쪽으로
        }
    }
    #endif

    /// 디버그용 문자열 (`defaults write ... simulateHeat advisory`)
    public init?(name: String) {
        switch name {
        case "normal": self = .normal
        case "caution": self = .caution
        case "advisory": self = .advisory
        case "alert": self = .alert
        default: return nil
        }
    }

    public static func < (lhs: HeatLevel, rhs: HeatLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// 폭염 대응 판단.
public enum HeatPolicy {
    public enum Action: Equatable {
        case none
        case advisory   // 주의보 발령 (경고만)
        case rest       // 경보 → 전투휴식 시작
        case resume     // 충분히 식음 → 근무 복귀
    }

    /// 열이 내린 뒤 이 시간만큼 유지돼야 복귀 (오락가락 방지)
    public static let coolDown: TimeInterval = 120

    public static func decide(level: HeatLevel, onDuty: Bool, resting: Bool, advised: Bool,
                              coolSince: Date?, now: Date) -> Action {
        if resting {
            guard level <= .caution, let coolSince else { return .none }
            return now.timeIntervalSince(coolSince) >= coolDown ? .resume : .none
        }
        guard onDuty else { return .none }
        if level >= .alert { return .rest }
        if level == .advisory && !advised { return .advisory }
        return .none
    }
}

/// 덮개 모드 관리자 명령. 가변 값은 정수 PID, 셸 인용한 사용자 플래그 경로, 셸 인용한 앱 시작 시각뿐이다.
///
/// 켤 때 "당직 감시병"을 함께 띄운다: 앱(PID)이 사라지거나 정지 플래그가 생기면 5초 안에 `disablesleep 0` 으로 되돌리는
/// root 백그라운드 셸. 스크립트는 파일이 아닌 인라인 문자열 — 사용자 권한으로 수정 가능한 파일을
/// root 로 실행하면 권한 상승 통로가 되기 때문.
public enum LidCommands {
    /// 감시병 표식 `bulchimbeon-watchdog-<pid>` 를 찾는 패턴. 자기 자신(이 명령을 실행하는 셸)과 매칭되지 않도록 `[g]` 정규식 트릭을 쓴다.
    static func markerPattern(_ pid: Int32) -> String { "bulchimbeon-watchdo[g]-\(pid)" }

    /// 명령 원문에 쓰는 표식 셸 단어. 셸이 이어 붙여 감시병 인자로는 `bulchimbeon-watchdog-<pid>` 가 되지만, 원문에는 그 글자가 없다.
    /// 원문은 osascript 인자에도 들어가는데, macOS 10.15+ 는 관리자 명령을 launchd 의 authtrampoline 아래에서 돌려
    /// osascript 가 pkill 의 조상이 아니다. 원문에 표식이 있으면 켤 때의 pkill 이 승인 중인 osascript 를 죽인다 (0.10.0~0.10.1).
    static func markerWord(_ pid: Int32) -> String { "'bulchimbeon-watchdo''g-\(pid)'" }

    /// 실측(이슈 #4, 실제 관리자 권한):
    /// 1. `do shell script ... with administrator privileges` 는 끝날 때 같은 프로세스 그룹을 정리해서
    ///    nohup 으로 띄운 감시병이 함께 죽었다 (일반 권한에서는 살아남음) → setsid() 로 새 세션 분리.
    /// 2. `A && B &` 는 셸이 묶음 전체를 하위 셸로 띄워, 그 하위 셸이 osascript 출력 통로를 쥔 채
    ///    감시병을 기다렸다 → osascript 가 끝나지 않아 앱이 결과를 못 받음.
    /// 그래서 perl 을 포그라운드로 실행하고, perl 이 자식을 fork → 자식이 setsid() 를 마친 것을 파이프로
    /// 확인한 뒤에만 부모가 종료한다 (분리 전에 정리당하는 경쟁 상태 없음). 표준 입출력은 /dev/null.
    /// 시스템 기본 perl(SIP 보호 /usr/bin)만 쓴다 — 앱 바이너리를 root 로 실행하지 않는다
    /// (사용자 권한으로 수정 가능한 파일이라 권한 상승 통로가 된다).
    /// 정지 플래그는 감시병이 내용물을 읽지 않고 `stat`으로 존재만 확인한다. BSD `stat`은
    /// `-L` 없이 lstat을 사용하므로 심볼릭 링크를 따라 다른 경로를 보지 않는다.
    /// 근무 시간은 앱이 관리하고, 근무가 끝나면 앱이 플래그를 만든다. 같은 앱 PID로 다시 켜면 먼저
    /// 기존 감시병을 SIGKILL 로 끝내고 하나만 새로 띄워 중첩하지 않는다. SIGKILL 은 아래 신호 처리를 거치지 않으므로,
    /// 옛 감시병이 방금 켠 `disablesleep 1` 을 되돌리지 않는다.
    /// 재부팅·시스템 종료는 모든 프로세스에 SIGTERM 을 보낸다. 감시병은 TERM·HUP·INT 를 받으면 원복하고 끝난다
    /// (실측 2026-11-13: 신호 처리가 없어 원복 없이 죽었다). 5초 쉬는 `sleep` 을 백그라운드로 돌리고 `wait` 해야
    /// 쉬는 중에도 신호를 바로 처리한다. trap 문구는 셸 전체를 감싼 작은따옴표 안이라 큰따옴표로 묶는다.
    /// 감시병의 표식은 `$0`(실행 중 인자)에만 있고 명령 원문에는 없다 (`markerWord`).
    /// 앱은 PID 만이 아니라 PID + 시작 시각(`$2`)으로 알아본다. 앱이 SIGKILL 로 끝난 뒤 5초 안에 다른 프로세스가 같은 PID 를
    /// 받아도 시작 시각이 달라 원복한다 (`kill -0` 은 root 에게 어느 사용자의 PID 든 살아 있다고 답한다).
    public static func enable(pid: Int32, started: ProcessStartTime, stopSignal: String, pmset: String = "/usr/bin/pmset") -> String {
        let watch = "trap \"\(pmset) -a disablesleep 0; exit 0\" TERM HUP INT; "
            + "while :; do if /usr/bin/stat -f %z \"$1\" >/dev/null 2>&1 || ! /bin/kill -0 \(pid) 2>/dev/null"
            + " || [ \"$(echo $(\(ProcessStartTime.psCommand(pid)) 2>/dev/null))\" != \"$2\" ]"
            + "; then \(pmset) -a disablesleep 0; exit 0; fi; /bin/sleep 5 & wait $!; done"
        let detach = "pipe(my $r, my $w); my $p = fork(); die unless defined $p; "
            + "if ($p) { close $w; <$r>; exit 0 } close $r; POSIX::setsid(); close $w; exec @ARGV"
        return "\(pmset) -a disablesleep 1 && { /usr/bin/pkill -KILL -f '\(markerPattern(pid))' || true; /usr/bin/perl -MPOSIX -e '\(detach)' /bin/sh -c '\(watch)' \(markerWord(pid)) \(shellQuote(stopSignal)) \(shellQuote(started.value)) </dev/null >/dev/null 2>&1; }"
    }

    public static func disable(pid: Int32, pmset: String = "/usr/bin/pmset") -> String {
        "\(pmset) -a disablesleep 0; /usr/bin/pkill -f '\(markerPattern(pid))'; true"
    }

    /// 감시병이 살아 있는지 확인할 때 쓰는 `pgrep -f` 패턴
    public static func watchdogPattern(pid: Int32) -> String { markerPattern(pid) }

    /// 어느 앱 PID 의 감시병이든 찾는 `pgrep -f` 패턴. 재실행 직후 옛 실행의 감시병이 아직 원복하는 중인지 볼 때 쓴다.
    public static let anyWatchdogPattern = "bulchimbeon-watchdo[g]-"

    /// 이 앱의 감시병이 살아 있는지 묻는 `/usr/bin/pgrep` 인자. 진짜 감시병은 늘 root(euid 0)로 돈다.
    /// `-u 0` 이 없으면 같은 사용자의 아무 프로세스나 인자에 표식을 넣어 "살아 있음"으로 속일 수 있다.
    public static func watchdogProbeArguments(pid: Int32) -> [String] { ["-u", "0", "-f", watchdogPattern(pid: pid)] }

    /// 어느 앱 PID 의 감시병이든 찾는 `/usr/bin/pgrep` 인자 (root 소유만)
    public static let anyWatchdogProbeArguments = ["-u", "0", "-f", anyWatchdogPattern]

    private static func shellQuote(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// 감시병이 앱을 알아보는 시작 시각 (`/bin/ps -o lstart=`). root 명령에 셸 인용해 들어가므로 영숫자·공백·`:` 만 받는다.
///
/// 시간대·로케일이 바뀌어도(여행 중 자동 시간대 등) 같은 글자가 나오도록 앱과 감시병 모두 `LC_ALL=C TZ=UTC0` 으로 읽고,
/// 공백은 한 칸으로 모은다 (감시병 쪽은 따옴표 없는 `echo $(…)` 로 같은 정규화를 한다).
public struct ProcessStartTime: Equatable, Sendable {
    public let value: String

    /// `ps -o lstart=` 출력. 비었거나 허용 글자 밖이면 nil (덮개 근무를 켜지 않는다).
    public init?(psOutput: String) {
        let words = psOutput.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        let value = words.joined(separator: " ")
        guard !value.isEmpty, value.utf8.count <= 64,
              value.unicodeScalars.allSatisfy({ ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0))) || $0 == " " || $0 == ":" })
        else { return nil }
        self.value = value
    }

    /// 앱이 자기 시작 시각을 읽을 때: 실행 파일, 인자, 환경
    public static let psPath = "/bin/ps"
    public static func psArguments(_ pid: Int32) -> [String] { ["-o", "lstart=", "-p", "\(pid)"] }
    public static let psEnvironment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C", "LC_ALL": "C", "TZ": "UTC0"]

    /// 감시병 셸에서 같은 값을 읽는 명령 (가변 값은 정수 PID 뿐)
    static func psCommand(_ pid: Int32) -> String { "LC_ALL=C TZ=UTC0 \(psPath) -o lstart= -p \(pid)" }
}

/// 프로세스별 CPU 사용률을 최근 `window` 초 평균으로 계산한다.
///
/// 실측: 5초 순간값으로 보면 15초마다 잠깐 도는 감시 스크립트·개발 서버 폴링이 2~6% 로 튀어
/// "작업 중"이 계속 갱신되고 교대가 영원히 일어나지 않았다. 60초 평균이면 이런 주기적 잡음은 1% 안팎으로 묻힌다.
public struct CPUHistory: Sendable {
    public typealias Sample = (times: [Int32: UInt64], at: Date)

    public let window: TimeInterval
    private var samples: [Sample] = []

    public init(window: TimeInterval = 60) { self.window = window }

    /// 새 샘플을 넣고, 창 크기에 가장 가까운 과거 샘플과 비교한 평균 CPU(%)를 돌려준다.
    public mutating func add(_ times: [Int32: UInt64], at now: Date) -> [Int32: Double] {
        samples.removeAll { now.timeIntervalSince($0.at) > window * 1.5 }
        let base = samples.last { now.timeIntervalSince($0.at) >= window } ?? samples.first
        samples.append((times, now))
        guard let base else { return [:] }
        let wall = now.timeIntervalSince(base.at) * 1_000_000_000
        guard wall > 0 else { return [:] }
        var result: [Int32: Double] = [:]
        for (pid, time) in times {
            guard let before = base.times[pid], time >= before else { continue }
            result[pid] = Double(time - before) / wall * 100
        }
        return result
    }
}

/// 🥽 야투경 (실험적): 덮개 근무 중 macOS 비공개 기능(CGVirtualDisplay)으로 가상 화면 하나를 띄워,
/// 덮개를 닫아도 화면·창이 살아 있게 한다 (스크린샷용). 기본 꺼짐.
public enum NightVisionPolicy {
    /// 가상 화면을 띄워 둘 때: 설정이 켜져 있고, 덮개 근무가 실제로 서 있을 때만.
    /// 덮개 잠자기가 아직 꺼지지 않았으면(관리자 승인 창이 떠 있는 동안 등) 기다린다. 전투휴식·대체 근무 중엔 내린다.
    public static func shouldHold(enabled: Bool, onDuty: Bool, resting: Bool, mode: DutyMode, lidSleepDisabled: Bool) -> Bool {
        enabled && onDuty && !resting && mode == .lid && lidSleepDisabled
    }

    public static func shouldHold(enabled: Bool, engine: DutyEngine) -> Bool {
        shouldHold(enabled: enabled, onDuty: engine.isOnDuty, resting: engine.resting,
                   mode: engine.effectiveMode, lidSleepDisabled: engine.lidSleepDisabled)
    }

    /// 가상 화면이 떠 있으면 근무 중 이등병은 야투경을 쓴다.
    public static func pose(_ pose: Sprites.Pose, active: Bool) -> Sprites.Pose {
        active && pose == .duty ? .nightVision : pose
    }

    /// 메뉴 토글 아래 상태 한 줄. 꺼져 있으면 nil.
    public static func statusLine(enabled: Bool, active: Bool, failed: Bool) -> String? {
        if failed {
            return L10n.t("⚠️ 이번 실행에서 가상 화면을 만들지 못함", "⚠️ Could not create the virtual screen this session",
                          "⚠️ 本次运行未能创建虚拟屏幕")
        }
        guard enabled else { return nil }
        return active
            ? L10n.t("🥽 착용 중 (가상 화면 1920×1080)", "🥽 Wearing (virtual screen 1920×1080)", "🥽 佩戴中（虚拟屏幕 1920×1080）")
            : L10n.t("대기 중 — 덮개 근무를 서면 야투경을 씀", "Standing by — worn once the lid watch is on",
                     "待命 — 合盖值班开始后戴上")
    }
}

/// 🚶 화면 위 순찰병의 걸음새. 근무 중엔 끝에서 끝까지 걷고, 야투경을 쓰면 조금 느리게
/// 몇 걸음씩 걷다가 멈춰 좌우를 살핀다 (조용히 지키는 걸음). 다른 자세는 걷지 않는다 (nil).
public enum PatrolGait: Equatable, Sendable {
    case march // 🪖 근무 중
    case prowl // 🥽 야투경

    public init?(_ pose: Sprites.Pose) {
        switch pose {
        case .duty: self = .march
        case .nightVision: self = .prowl
        case .standby, .salute, .patrol, .sleeping, .heat: return nil
        }
    }

    /// 걷는 속도 (pt/s)
    public var speed: Double { self == .march ? 45 : 30 }
    /// 걸음 프레임 간격 (초)
    public var stepInterval: Double { self == .march ? 0.25 : 0.35 }
    /// 살피기 프레임 간격 (초)
    public static let lookInterval = 0.5

    /// 다음에 멈출 곳. `end` 는 걷는 방향의 끝. 야투경은 한 번에 240pt 까지만 걷는다.
    public func target(from x: Double, toward end: Double) -> Double {
        guard self == .prowl else { return end }
        return x < end ? min(end, x + 240) : max(end, x - 240)
    }

    /// 오른쪽을 보고 걷는 프레임 (왼쪽은 이것을 `mirrored()`)
    public func walkFrames(theme: UniformTheme) -> [PixelSprite] {
        switch self {
        case .march: Sprites.frames(.patrol, theme: theme)
        case .prowl: [Sprites.nightWalkA, Sprites.nightWalkB].map { theme.dress($0) }
        }
    }

    /// 멈춰서 좌우를 살피는 프레임 (`lookInterval` 마다, 마지막에 렌즈 반짝). 쉬지 않고 걷는 걸음새는 빈 배열.
    public func lookFrames(theme: UniformTheme) -> [PixelSprite] {
        guard self == .prowl else { return [] }
        let eyes = theme.dress(Sprites.nightVision), glint = theme.dress(Sprites.nightVisionGlint)
        return [eyes, eyes, eyes.mirrored(), eyes.mirrored(), glint, eyes]
    }
}

/// 한 걸음을 시작해도 되는지. 거리나 시간이 없거나 시작과 끝이 같으면
/// 완료 처리가 바로 다음 걸음을 부르는 공회전이 되므로 제자리(idle)로 둔다.
public enum PatrolMotion: Equatable, Sendable {
    case walk(duration: Double)
    case idle

    /// 이보다 짧은 이동은 제자리와 같다 (끝 도착으로 보던 1pt).
    public static let minimumDistance: Double = 1
    /// 이보다 빨리 끝난 걸음의 완료 처리는 다음 걸음을 시작하지 않는다.
    public static let minimumRestartGap: Double = 0.2

    /// 화면 폭이 sprite 와 여백을 빼고도 한 걸음은 남아 있는지.
    public static func trackIsWalkable(margin: Double, maxX: Double) -> Bool {
        margin.isFinite && maxX.isFinite && maxX - margin > minimumDistance
    }

    /// `speed` 는 pt/s. 걸을 수 있으면 지속 시간(초, 0.1 이상). 아니면 `.idle` (완료를 예약하지 않는다).
    public static func decide(from x: Double, to target: Double, speed: Double) -> PatrolMotion {
        guard x.isFinite, target.isFinite, speed.isFinite, speed > 0 else { return .idle }
        let distance = abs(target - x)
        guard distance > minimumDistance else { return .idle }
        let duration = distance / speed
        guard duration.isFinite, duration > 0 else { return .idle }
        return .walk(duration: max(0.1, duration))
    }

    /// 직전 걸음을 시작한 뒤 `elapsed` 초 만에 완료가 돌면 다시 걷지 않는다.
    public static func completionMayRestart(elapsed: Double) -> Bool {
        elapsed.isFinite && elapsed >= minimumRestartGap
    }
}
