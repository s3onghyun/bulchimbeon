# Night vision manual verification / 야투경 수동 검증

Night vision (`nightVision`, experimental) uses the private macOS `CGVirtualDisplay` class, so it has no unit test beyond the
Core policy. Run this on a disposable local build. If another virtual-display app (DeskPad, BetterDisplay) is running, it may
keep running: the app uses its own vendor/product/serial (`0x4243`/`0x4244`/`0x20261201`) so both screens can coexist, but
quitting it first makes the checks below unambiguous.

`online displays` below means a list printed with the public CoreGraphics API, for example:

```sh
swift -e 'import CoreGraphics; var n: UInt32 = 0; var ids = [CGDirectDisplayID](repeating: 0, count: 16)
CGGetOnlineDisplayList(16, &ids, &n); for id in ids.prefix(Int(n)) { print(id, CGDisplayVendorNumber(id), CGDisplayModelNumber(id), CGDisplayPixelsWide(id), CGDisplayPixelsHigh(id)) }'
```

The app's screen shows vendor `16963` (`0x4243`), model `16964` (`0x4244`), `1920 1080`.

1. Build with `make app`. To keep the test copy's duty log apart, launch it with its own home:
   `open -n dist/Bulchimbeon.app --env CFFIXED_USER_HOME="$(mktemp -d)"`. Settings are **not** kept apart: on macOS 27.2.1
   `defaults write` under `CFFIXED_USER_HOME` still wrote the real `io.github.s3onghyun.bulchimbeon` domain, so run
   `defaults read io.github.s3onghyun.bulchimbeon` first and put back what you change.
2. **Off by default.** Select **Stay awake with lid closed**. The menu shows **Night vision: keep a virtual screen while the lid is closed (experimental)** unticked. Start a 30-minute watch and approve the admin prompt. `online displays` has no `16963 16964` screen.
3. **On.** Tick night vision. Within five seconds `online displays` lists `16963 16964 1920 1080`, the duty log has "🥽 Night vision on", the menu-bar soldier wears the four-lens goggles, and `pmset -g assertions` lists `PreventUserIdleDisplaySleep` named "Bulchimbeon night vision: …".
   Under the toggle the menu reads **🥽 Wearing (virtual screen 1920×1080)** (before the lid watch starts, **Standing by — worn once the lid watch is on**; after a creation failure, **⚠️ Could not create the virtual screen this session** whether or not the item is ticked). With patrol mode on, the goggled private keeps walking below the menu bar, slower than on duty, stopping every 240 pt or so to look left and right (lens glint) and turning at the screen edges.
4. **Lid closed.** With power connected, close the lid for two minutes. Over SSH (or from a terminal that has Screen Recording permission), `online displays` still lists the screen and `screencapture -x /tmp/nv.png` succeeds; `pmset -g log | grep -i " Sleep "` shows no new sleep. Open the lid.
5. **Watch ends.** Choose **Stand down**. The screen disappears from `online displays` at once, the duty log has "🥽 Night vision off", and the display-sleep assertion is gone.
6. **Other modes.** Switch to **Display may sleep** and start a watch: no virtual screen, and the night-vision item is hidden.
7. **Approval cancelled.** Select lid mode, start a watch and cancel the admin prompt. The watch falls back to a system watch and no virtual screen appears.
8. **Quit and crash.** Start a lid-closed watch with night vision on, then quit from the menu: the screen is gone. Repeat and end it with `pkill -KILL -x Bulchimbeon`: macOS removes the screen with the process (no watchdog needed).
9. **Unsupported macOS.** On a macOS without the private class the item is greyed out and a watch runs normally. If the class exists but the screen cannot be created, the duty log has one "⚠️ Night vision failed" line, the item is greyed out until the app restarts, and the watch continues. (Not reproducible on demand; check the item on each new major macOS.)
10. Finish: untick night vision, quit the test copy, remove the temporary home, restart any virtual-display app you quit, and check `pmset -g` as in [lid-watchdog-verification.md](lid-watchdog-verification.md) step 10.

## 한국어

야투경(`nightVision`, 실험적)은 macOS 비공개 클래스 `CGVirtualDisplay` 를 쓰므로 Core 정책 말고는 단위 시험이 없다.
일회성 로컬 빌드에서 시험한다. DeskPad·BetterDisplay 같은 가상 화면 앱이 떠 있어도 불침번은 고유 vendor/product/serial
(`0x4243`/`0x4244`/`0x20261201`)을 써서 같이 돌 수 있지만, 먼저 끄면 아래 확인이 헷갈리지 않는다.

아래 `online displays` 는 위 영어 절의 `swift -e` 명령(공개 CoreGraphics API)으로 출력한 화면 목록이다. 불침번 화면은
vendor `16963`, model `16964`, `1920 1080` 으로 보인다.

1. `make app` 으로 빌드한다. 근무일지를 따로 쓰려면 `open -n dist/Bulchimbeon.app --env CFFIXED_USER_HOME="$(mktemp -d)"` 로 띄운다.
   설정은 **따로 놓이지 않는다**: macOS 27.2.1 에서 `CFFIXED_USER_HOME` 을 준 `defaults write` 도 실제
   `io.github.s3onghyun.bulchimbeon` 도메인에 썼다. 먼저 `defaults read io.github.s3onghyun.bulchimbeon` 으로 적어 두고 바꾼 값을 되돌린다.
2. **기본 꺼짐.** **덮개 닫아도 깨어 있음** 을 고르면 **야투경: 덮개 닫아도 화면 유지 (실험적)** 이 꺼진 채 보인다. 30분 근무를 서고 관리자 승인을 한다. `online displays` 에 `16963 16964` 화면이 없다.
3. **켜기.** 야투경을 켠다. 5초 안에 `online displays` 에 `16963 16964 1920 1080` 이 보이고, 근무일지에 "🥽 야투경 착용", 메뉴바 이등병이 4안 야투경을 쓰고, `pmset -g assertions` 에 "Bulchimbeon night vision: …" 이름의 `PreventUserIdleDisplaySleep` 이 있다.
   토글 아래에 **🥽 착용 중 (가상 화면 1920×1080)** 이 보인다 (덮개 근무 전이면 **대기 중 — 덮개 근무를 서면 야투경을 씀**, 생성에 실패했으면 켬·끔과 상관없이 **⚠️ 이번 실행에서 가상 화면을 만들지 못함**). 순찰 모드가 켜져 있으면 야투경을 쓴 이등병이 메뉴바 아래를 근무 때보다 느리게 걷다가 240pt 쯤마다 멈춰 좌우를 살피고(렌즈 반짝), 화면 끝에서 돌아선다.
4. **덮개 닫기.** 전원을 연결한 채 덮개를 2분 닫는다. SSH(또는 화면 기록 권한이 있는 터미널)에서 `online displays` 에 화면이 그대로 있고 `screencapture -x /tmp/nv.png` 가 성공하며, `pmset -g log | grep -i " Sleep "` 에 새 잠자기가 없다. 덮개를 연다.
5. **근무 종료.** **근무 종료** 를 누르면 화면이 바로 `online displays` 에서 사라지고, 근무일지에 "🥽 야투경 벗음", 화면 잠자기 방지도 풀린다.
6. **다른 근무 형태.** **화면은 꺼져도 맥은 깨어 있음** 으로 근무를 서면 가상 화면이 없고 야투경 항목도 보이지 않는다.
7. **승인 취소.** 덮개 근무를 시작하고 관리자 암호 창을 취소한다. 시스템 근무로 대체되고 가상 화면은 생기지 않는다.
8. **종료·강제 종료.** 야투경을 켠 덮개 근무 중 메뉴로 종료하면 화면이 사라진다. 다시 띄워 `pkill -KILL -x Bulchimbeon` 으로 끝내도 macOS 가 프로세스와 함께 화면을 거둔다 (감시병 불필요).
9. **지원하지 않는 macOS.** 비공개 클래스가 없으면 항목이 비활성이고 근무는 평소대로 선다. 클래스는 있는데 화면을 만들지 못하면 근무일지에 "⚠️ 야투경 실패" 한 줄이 남고, 앱을 다시 띄울 때까지 항목이 비활성이며 근무는 계속한다. (일부러 재현할 수 없으니 새 메이저 macOS 마다 항목을 확인한다.)
10. 마무리: 야투경을 끄고 시험 앱을 종료한 뒤 임시 홈을 지우고, 꺼 둔 가상 화면 앱을 다시 켜고, [lid-watchdog-verification.md](lid-watchdog-verification.md) 10번처럼 `pmset -g` 를 확인한다.
