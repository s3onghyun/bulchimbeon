# 호환성 약속 (Compatibility)

1.0부터 아래 항목은 **메이저 버전(2.0)이 바뀌기 전까지 이름·값·형식을 바꾸지 않는다.**
스크립트나 `defaults write` 로 불침번을 다루는 사람이 업데이트 때문에 깨지지 않게 하기 위해서다.

약속은 `Tests/BulchimbeonCoreTests/CompatibilityTests.swift` 로 고정돼 있다.
설정 키·허용 값은 공유 픽스처 `testdata/engine/settings.json` 으로 Swift Core 와 리눅스용 Go 엔진 양쪽에서 함께 고정된다 (§5).
이 테스트가 실패하는 변경은 실수이거나, 의도했다면 CHANGELOG 에 **호환성 깨짐**으로 적고 메이저 버전을 올려야 한다.

> 1.0 전(0.x)에도 이 문서의 항목은 가능한 한 지킨다. 바꿔야 하면 CHANGELOG 에 먼저 적는다.

## 1. 설정 (UserDefaults)

도메인: `io.github.s3onghyun.bulchimbeon`

| 키 | 형식 | 허용 값 (밖이면 기본값) | 기본값 | 메뉴 |
|----|------|------------------------|--------|------|
| `dutyMode` | 문자열 | `display` · `system` · `lid` | `system` | 근무 형태 |
| `batteryFloor` | 정수 | `0`(끄기) · `10` · `20` · `30` | `20` | 배터리 철수 기준 |
| `agentGraceMinutes` | 정수 | `1` · `3` · `5` · `10` | `5` | 에이전트 근무 설정 ▸ 조용해진 뒤 교대까지 |
| `agentWatchCountsIdle` | 불리언 | `true` · `false` | `false` | 에이전트 근무 설정 ▸ 열려만 있는 세션도 근무로 인정 |
| `customAgents` | 문자열 배열 | 실행 파일 이름 | 없음 | (메뉴 없음) |
| `patrolEnabled` | 불리언 | `true` · `false` | `true` | 🚶 순찰 모드 |
| `patrolScale` | 정수 | `2` · `3` | `2` | 이등병 크기 |
| `uniformTheme` | 문자열 | `default` · `navy` · `arctic` · `desert` (테마 id) | `default` | 🧥 군복 |
| `checkForUpdates` | 불리언 | `true` · `false` | `true` | 새 버전 확인 (하루 한 번) |
| `nightVision` | 불리언 | `true` · `false` | `false` | 근무 형태가 덮개일 때 ▸ 야투경: 덮개 닫아도 화면 유지 (실험적) |

```bash
defaults write io.github.s3onghyun.bulchimbeon customAgents -array goose amp
defaults write io.github.s3onghyun.bulchimbeon agentGraceMinutes -int 10
defaults write io.github.s3onghyun.bulchimbeon checkForUpdates -bool false   # 업데이트 확인 끄기
```

`checkForUpdates` 가 켜져 있으면 하루 한 번까지 GitHub 에 최신 릴리스만 묻는다 (README "업데이트"). 끄면 묻지 않고, 이미 알던 새 버전도 메뉴에서 감춘다.

앱 언어는 macOS 표준인 앱 도메인 `AppleLanguages` 를 쓴다 (메뉴 **언어 / Language**).

`nightVision` 은 실험 기능이다. 키 이름과 값 형식은 지키지만, macOS 비공개 기능(`CGVirtualDisplay`)을 쓰므로 켜 두어도 그 macOS 에 비공개 클래스가 없으면 메뉴가 비활성이고, 가상 화면을 만들지 못하면 근무일지에 한 줄 남기고 그 앱 세션 동안 메뉴가 비활성이 된 채 근무만 선다.

`uniformTheme` 의 테마 id 는 한 번 출시되면 이름을 바꾸거나 없애지 않는다. 테마는 늘어날 수 있다.
군복은 사용자가 메뉴에서 고른 것만 입는다 (언어·지역으로 자동 선택하지 않는다). 테마의 색·모양은 약속하지 않는다.

### 리눅스 설정 (`bulchimbeon config`)

리눅스에서는 `defaults write` 대신 JSON 설정 파일을 쓴다. 키 이름·값 형식은 위 표와 같다.

| 항목 | 내용 |
|------|------|
| 위치 | `$XDG_CONFIG_HOME/bulchimbeon/settings.json` (기본 `~/.config/bulchimbeon/settings.json`) |
| 바꾸기 | `bulchimbeon config set <키> <값>...` · `config get <키>` · `config unset <키>` · `config list` |
| 적용되는 키 | `batteryFloor`, `agentGraceMinutes`, `agentWatchCountsIdle`, `customAgents`, `checkForUpdates`. 데몬이 5초마다 다시 읽는다 |
| `uniformTheme` | 트레이 아이콘(`bulchimbeon tray`)의 군복. 트레이의 🧥 군복 메뉴도 이 키를 쓰고, 트레이가 1초마다 다시 읽는다 |
| `dutyMode` | 저장은 되지만 리눅스 v0.1 은 항상 `system` 으로 근무한다 |
| `patrolEnabled`, `patrolScale`, `nightVision` | macOS 전용. `config set` 이 거부한다 |
| `language` | 리눅스 전용 (`AppleLanguages` 대신): `system`(기본, `LANGUAGE`·`LC_ALL`·`LC_MESSAGES`·`LANG` 을 따름) · `ko` · `en` · `zh` (중국어 간체) |
| `xfceKeepAwake` | 리눅스 전용, `true`·`false`(기본). `true` 면 XFCE 에서 근무 중 `org.freedesktop.PowerManagement` 절전 억제를 잡아 자동 절전을 막는다. 대신 xfce4-power-manager 가 화면을 켜 두고 잠그지 않는다. 데몬이 5초마다 다시 읽는다 |

```bash
bulchimbeon config set customAgents goose amp
bulchimbeon config set agentGraceMinutes 10
```

파일을 직접 고쳐도 되지만, 허용 값 밖이면 macOS 처럼 기본값으로 돌아간다 (`bulchimbeon status` 에 무시한 값이 표시된다).

### 약속하지 않는 키

재시작 후 근무를 이어가기 위한 내부 상태다. 직접 바꾸지 말 것. 언제든 바뀔 수 있다.

| 키 | 용도 |
|----|------|
| `dutyOrder`, `dutyOrderUntil` | 진행 중인 근무 명령. 이 둘과 `dutyMode`·`hasSeenWelcome` 이 모두 없으면 새 설치의 첫 실행으로 보고 에이전트 근무를 켠다 |
| `lidEngagedByUs` | 덮개 잠자기를 이 앱이 껐는지 (원복용) |
| `hasSeenWelcome` | 메뉴의 첫 실행 안내를 닫았는지 |
| `simulateHeat` | 시험용 발열 흉내 (`advisory` · `alert` · `normal`) |
| `updateLastCheck`, `updateLatestVersion`, `updateCriticalBelow` | 마지막 업데이트 확인 시각과 그때 알게 된 최신 버전·중요 수정 범위 (하루 한 번 묻기, 재시작 후 표시) |

## 2. 실행 인자

| 인자 | 동작 |
|------|------|
| `--agent-watch` | 실행하자마자 에이전트 근무 시작 |
| `--diagnose` | 감지되는 에이전트를 표준 출력으로 보여주고 종료. **출력 내용은 사람이 읽는 용도이며 형식은 약속하지 않는다** |

`--demo`, `--demo-scale` 은 홍보 영상 녹화용이라 약속하지 않는다.

### 리눅스 명령

리눅스의 `bulchimbeon` 명령은 v0.1 이다. 아래 명령 이름은 위 실행 인자와 같은 기준으로 지키고, 바꿔야 하면 CHANGELOG 에 먼저 적는다.

| 명령 | 동작 |
|------|------|
| `bulchimbeon run` | 에이전트 근무 데몬 (systemd 사용자 유닛이 실행). `--agent-watch` 도 받는다 (같은 뜻) |
| `bulchimbeon status` | 지금 깨워 두는 중인지와 이유. 데몬이 돌지 않으면 종료 코드 `3` |
| `bulchimbeon doctor` | 데스크톱 세션·systemd·logind·polkit 점검 |
| `bulchimbeon config` | 위 리눅스 설정 |
| `bulchimbeon tray` | 데스크톱 패널의 트레이 아이콘 (StatusNotifierItem). 트레이 호스트나 세션 버스가 없거나 데몬을 한 번도 돌리지 않은 사용자면 한 줄 남기고 종료 코드 `0`. 데몬과 따로 돌며, 없어도 근무는 그대로 |

`status`·`doctor` 의 **출력 내용은 사람이 읽는 용도이며 형식은 약속하지 않는다.** 트레이의 메뉴 구성·문구·아이콘도 약속하지 않는다.
자동 시작 항목의 위치(`/etc/xdg/autostart/bulchimbeon-tray.desktop`, `~/.config/autostart/bulchimbeon-tray.desktop`)는 지킨다.
환경 변수 `BULCHIMBEON_DEBUG=1` 의 출력도 디버깅용이라 형식을 약속하지 않는다.

## 3. 근무일지

| 항목 | 약속 |
|------|------|
| 위치 (macOS) | `~/Library/Application Support/Bulchimbeon/duty-log.txt` |
| 위치 (리눅스) | `$XDG_STATE_HOME/bulchimbeon/duty-log.txt` (기본 `~/.local/state/bulchimbeon/duty-log.txt`) |
| 회전 | 1MB를 넘으면 `duty-log.txt.1` 로 옮기고 새로 쓴다 (한 세대만 보관) |
| 줄 형식 | `<ISO 8601 UTC 시각>` + 공백 두 칸 + `<내용>` + 줄바꿈. 한 항목은 항상 한 줄 |
| 권한 | 파일 `0600`, 디렉토리 `0700` |

```text
2026-10-14T05:41:00Z  근무 투입 — 4시간, 화면은 꺼져도 맥은 깨어 있음 (caffeinate -i)
```

**내용 문구는 약속하지 않는다.** 언어 설정을 따르고, 더 알기 쉽게 바뀔 수 있다.
줄 단위로 시각을 잘라 쓰는 것(`cut -c1-20`, `awk '{print $1}'`)은 안전하다.

줄 형식·회전·권한은 리눅스에서도 같다 (`testdata/engine/duty_log.json` 으로 양쪽에서 고정).

## 4. 그 밖에 약속하지 않는 것

- 감지 기준의 세부 값 (CPU 문턱, 평균 구간, 확인 주기). 실측으로 더 나아지면 바꾼다
- 메뉴 구성과 문구, 이등병 대사·스프라이트
- 번들 ID 외의 내부 구조, Core 모듈의 Swift API, Go 패키지(`internal/`)의 API
- 리눅스 데몬의 상태 파일 `$XDG_STATE_HOME/bulchimbeon/state.json` (`status` 용 내부 파일)과 업데이트 확인 기록 `update.json`
- 업데이트 확인의 요청 주소·주기·메뉴 문구, 릴리스 노트의 중요 수정 표시 형식 (`testdata/engine/update.json`)

## 5. 운영체제가 달라도 엔진 동작은 같다

macOS 앱(Swift Core)과 리눅스 데몬(Go, `internal/engine`)은 같은 엔진 동작을 공유한다.
에이전트 판별, CPU 평균, 근무 상태 머신, 배터리·폭염 규칙, 근무일지 줄, 이등병 대사가
`testdata/engine/*.json` 골든 픽스처로 고정돼 있고, Swift 테스트와 Go 테스트가 **같은 파일**을 돌린다.
Swift Core 가 기준이다: 동작을 바꾸려면 Swift 를 먼저 고치고 픽스처를 갱신한 뒤 Go 를 맞춘다 (`testdata/engine/README.md`).
