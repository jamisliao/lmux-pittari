<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <img src="assets/logo.svg" alt="lmux-pittari" width="240">
  </picture>
</p>

<h3 align="center">lmux-pittari — light mux, just right.</h3>

<p align="center">
  하루 종일 Claude Code, Codex, Antigravity (<code>agy</code>)와 함께 일하기 위해 만든 가벼운 네이티브 macOS 3패널 터미널 워크벤치.<br>
  원작자 <a href="https://github.com/sooftware">@sooftware</a>와 <a href="https://github.com/sooftware/lmux">sooftware/lmux</a>에 대한 존경을 담아 <strong>lmux</strong>라는 이름을 그대로 유지했습니다.<br>
  <em>pittari</em>(ぴったり, 일본어로 "딱 알맞은") — 극도로 가벼운 코어 위에 매일의 멀티 에이전트 개발에 꼭 필요한 기능만 과하지도 부족하지도 않게 담았습니다.
</p>

<p align="center">
  <a href="https://github.com/jamisliao/lmux-pittari/releases/latest/download/lmux-arm64.dmg">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/download-macos-dark.svg">
      <img src="assets/download-macos.svg" alt="Download app for macOS" width="146" height="60">
    </picture>
  </a>
</p>

<p align="center">
  <a href="README.md">English</a> | <a href="README.zh-TW.md">繁體中文</a> | <a href="README.ja.md">日本語</a> | 한국어
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-2E3440?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/built%20on-libghostty-5E81AC" alt="built on libghostty">
  <a href="https://github.com/jamisliao/lmux-pittari/releases/latest"><img src="https://img.shields.io/github/v/release/jamisliao/lmux-pittari?label=release&color=88C0D0" alt="latest release"></a>
  <img src="https://img.shields.io/badge/license-MIT-A3BE8C" alt="MIT">
</p>

<p align="center">
  macOS 14+, Apple Silicon · Fork of <a href="https://github.com/sooftware/lmux">sooftware/lmux</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/pittari-hero-dark.png">
    <img src="assets/screenshots/pittari-hero-light.png" alt="lmux-pittari 3패널 Liquid Glass 워크벤치" width="100%">
  </picture>
</p>

---

## 왜 lmux-pittari인가요?

요즘 터미널 앱들은 내장 브라우저, SSH 워크스페이스, 수백 개의 설정을 끌어안으며 점점 무거워지고 있습니다. 하지만 여러 AI 에이전트를 동시에 띄워 두고 하루 종일 개발할 때 정말 필요한 것은 분명합니다.

- **낮은 전력 소모와 쾌적함**: 워크스페이스를 십여 개 열어 두어도 조용히 대기합니다.
- **한눈에 보이는 상태와 사용량**: 탭을 오가거나 외부 스크립트를 덕지덕지 붙이지 않아도 각 에이전트 상태, 서브에이전트 진행 상황, 쿼터 초기화 카운트다운을 바로 확인합니다.
- **문서·Git Diff 확인과 보조 터미널**: 에이전트가 작성한 문서와 변경 사항을 바로 보고, 필요할 때만 보조 터미널을 열었다 닫아 중앙 터미널의 너비를 그대로 지킵니다.
- **안전한 명령어 인계와 깔끔한 격리**: 외부 터미널이나 IDE에서 실행 중인 CLI 도구는 절대 방해하지 않습니다.

[sooftware/lmux](https://github.com/sooftware/lmux)는 네이티브 Swift + libghostty 기반의 훌륭한 경량 토대를 만들었습니다. 본 프로젝트는 원작자 [@sooftware](https://github.com/sooftware)에 대한 존경을 표하기 위해 **lmux** 이름(및 `lmux.app` / `lmux` CLI)을 의도적으로 유지하고, 그 가벼운 철학을 지키면서 매일의 멀티 에이전트 개발에 "딱 알맞은(pittari)" 워크플로우를 더했습니다.

---

## lmux-pittari의 핵심 기능

### 1. 우측 Inspector 사이드바 (`⌥⌘B`로 언제든 토글)

프리뷰, Git Diff, 확인 요청 패널, 보조 터미널을 오른쪽 패널에 모았습니다. 필요할 때만 열고, 단축키 하나로 닫으면 즉시 중앙 터미널에 전체 너비를 돌려줍니다.

- **Inspector 터미널 (사이드바 터미널)**<br>
  워크스페이스마다 우측 Inspector 안에 독립된 보조 셸을 열 수 있습니다(중앙 터미널의 현재 작업 디렉터리에서 시작). 중앙을 좌우 분할해 긴 파일 경로가 줄바꿈되는 불편 없이, Inspector를 접으면 중앙 너비가 바로 복구되고 다시 펼치면 숨겨져 있던 동안의 출력과 함께 기존 셸을 그대로 이어갑니다. 포그라운드 작업이 실행 중일 때 닫으려 하면 확인 창으로 실수를 방지합니다.

- **듀얼 트랙 실시간 파일 프리뷰 (Markdown / Mermaid / HTML / 일반 텍스트)**<br>
  터미널의 프리뷰 가능한 파일 경로(상대 경로, `docs/design.md:12` 같은 `:줄번호`, OSC 8 링크 지원)를 `⌘`-click하면 커서 위치에 열기 메뉴가 나타납니다. 첫 줄에서 실제 전체 경로를 확인한 뒤 **우측 사이드바에서 실시간 프리뷰**, **새 탭에서 프리뷰**, **기본 앱으로 열기**, **Finder에서 보기**, **경로 복사** 중 선택할 수 있습니다.
  - **Markdown**: 제목, 표, 목록, 인용, Callout(`> [!NOTE]` 등), 상대 경로 이미지, **오프라인 Mermaid 다이어그램 렌더링**을 지원합니다. 앱/시스템 라이트·다크 테마에 자동 동기화되며, 내장 HTML 태그는 실행하지 않고 원문 텍스트로만 표시합니다.
  - **HTML**: 같은 폴더의 CSS·이미지와 외부 CDN 스크립트를 정상 로드해 에이전트가 만든 리포트나 프로토타입을 바로 확인할 수 있습니다. 쿠키와 스토리지는 저장하지 않으며 닫으면 즉시 삭제됩니다.
  - **일반 텍스트**: macOS가 텍스트로 인식하는 파일(`.txt`, `.sh`, `.yaml`, `.json`, `.log`, `.py` 등)을 고정폭 글꼴로 자동 줄바꿈하여 원문 그대로 표시하며 **절대 실행하지 않습니다**(실행 권한이 있는 셸 스크립트도 읽기 전용).
  - **자동 새로고침 (Live Reload)**: 파일이 있는 디렉터리를 감시해 임시 파일 저장 후 이름 바꾸기(atomic save) 방식에도 즉시 반응하며, 스크롤 위치를 유지한 채 갱신합니다. 옵트인 설계로 프리뷰를 열기 전에는 `WKWebView`를 띄우지 않습니다.

- **세션 문서 (Session Documents)**<br>
  현재 세션과 관련된 문서들을 한곳에 모아 클릭 한 번으로 실시간 프리뷰로 전환합니다.

- **컨텍스트 요약 (Workspace Digest)**<br>
  온디바이스 Apple Intelligence로 대화 청크를 점진적으로 요약하고 `/clear` 이후에도 유지되는 워크스페이스 요약을 제공합니다. 백그라운드 Git 상태는 하단 푸터에 실시간으로 표시됩니다.

- **실행 기록 및 텔레메트리 (Activity & Telemetry)**<br>
  실시간 Tool Call 스트림, 백그라운드 서브에이전트의 상태·경과 시간·토큰 사용량, Prompt Cache 적중 정보, 예상 비용, 쿼터 상세 내역을 확인합니다.

- **Inspector Ask 패널 및 에이전트 CLI (`lmux ask`, `lmux inspector`, Worker Tab)**<br>
  `lmux ask`로 구동되는 네이티브 SwiftUI 확인 패널(토큰 소모 없는 로컬 컨텍스트 및 Diff 인용 지원)과 함께, 워크스페이스 범위의 `lmux inspector` 제어 및 비밀번호 입력 보호 기능이 있는 단일 계층 백그라운드 **Worker Tab**(`lmux new-tab --background`, `wait`, `read`, `send`, `close`)을 제공합니다.

<p align="center">
  <img src="assets/screenshots/pittari-inspector-dark.png" alt="lmux-pittari 우측 Inspector 실행 기록·쿼터·텔레메트리 패널" width="100%">
</p>

---

### 2. 하단 글래스 커맨드 독 & 네이티브 Agent HUD 푸터

- **네이티브 Agent HUD 푸터 (Claude Code & Codex 사용량 및 초기화 카운트다운 기본 지원)**<br>
  창 하단에 그룹화된 글래스 캡슐로 현재 터미널 탭의 **상태, 경과 시간, 모델명, 실행 중인 서브에이전트 수, Context Window 사용량, Git 브랜치 요약**을 표시하며, 공식 사용량 및 초기화 정보를 네이티브로 통합했습니다.
  - **Claude Code**: 투명한 Status Line Bridge를 통해 공식 텔레메트리를 읽어(기존 Claude HUD / status line 설정과 출력은 그대로 유지) **공식 Context 사용량, 5시간 및 주간(7일) 쿼터 사용률, 실시간 초기화 카운트다운**을 표시합니다. 기간이 만료되면 자동으로 "업데이트 대기" 상태로 전환되고 다음 유효 리포트 수신 시 즉시 갱신됩니다.
  - **Codex**: 로컬 rollout 및 계정 한도 데이터를 네이티브로 읽어 **주간 쿼터 사용률과 초기화 카운트다운**을 쿼터 그룹별로 정확히 표시합니다.
  - **이벤트 기반, 제로 폴링**: 이벤트가 도착할 때만 데이터를 갱신하고 카운트다운과 경과 시간은 화면 클록으로만 계산합니다. 불필요한 백그라운드 프로세스 실행, 반복 파일 읽기, 네트워크 요청이 전혀 없으며 창이 좁아지면 보조 항목부터 자연스럽게 접어 핵심 상태·모델·쿼터 카운트다운을 유지합니다.
  - 푸터의 각 지표를 클릭하면 우측 Inspector의 해당 탭으로 바로 이동합니다.

- **Session Command Dock (중앙 터미널 하단 3아이콘 글래스 캡슐)**<br>
  - **명령어 인계 (Command Handoff)**: Claude Code 응답의 `lmux-command` 코드 블록이나 `## Beat Handoff`의 `next:` 지시를 자동 파싱합니다. 붙여넣기 가능한 명령이 1건이면 클릭 한 번으로 빈 셸 초안에 안전하게 입력(자동 실행 안 함)하며, 여러 건이면 카드 목록에서 바로 붙여넣기/복사할 수 있습니다.
  - **Inspector 터미널 바로가기**: 워크스페이스 셸을 유지한 채 우측 Inspector의 터미널 탭으로 바로 전환합니다.
  - **세션 문서 바로가기**: 우측 Inspector의 문서 탭을 열어 즉시 프리뷰합니다.

<p align="center">
  <img src="assets/screenshots/pittari-hud-dock-dark.png" alt="lmux-pittari 하단 Agent HUD 푸터 및 Session Command Dock 팝오버" width="100%">
</p>

---

### 3. Apple Liquid Glass 3패널 워크벤치 & 좌측 사이드바

- **듀얼 테마 Apple Liquid Glass 디자인 시스템**<br>
  라이트 테마 **High-Key Crystal**과 다크 테마 **Obsidian Midnight**을 제공하며, 중앙 타이틀바에 상태 표시등·워크스페이스 이름·Git 브랜치·디렉터리를 담은 글래스 캡슐을 배치했습니다. 패널 크기를 조절하는 동안에는 자동으로 드래그 부하 저감 모드가 동작해 부드러움을 유지하며, macOS의 **투명도 줄이기** 및 **동작 줄이기** 설정도 완벽히 지원합니다.

- **사이드바 탭 트리 (Sidebar Tab Tree)**<br>
  워크스페이스를 둥근 글래스 카드로 표시하고 상태 필터와 펼침 화살표를 제공합니다. 펼치면 하위 모든 탭의 유형(터미널/프리뷰), 제목, 개별 에이전트 상태를 한눈에 보고 클릭해 전환하거나 닫을 수 있습니다.

- **사이드바 알림 바 (Notification Bar)**<br>
  좌측 사이드바 하단에 상주하는 높이 조절 가능 알림 바로, 최근 알림을 글래스 카드(작업 이름, 워크스페이스, 메시지 요약)로 보여주고 현재 포커스된 탭의 최신 알림을 강조 표시합니다.

---

### 4. 멀티 에이전트 퍼스트클래스 지원 (Claude Code / Codex / Antigravity)

- **Antigravity (`agy` CLI) 완전 통합**<br>
  Claude Code, Codex와 동일하게 전체 라이프사이클 Hook, 사이드바·푸터 상태 추적, 입력 대기 알림, 재실행 시 세션 복원(`agy --resume`)을 지원하며 `~/.gemini/config/hooks.json`의 기존 사용자 Hook과도 충돌 없이 공존합니다.

- **정교한 에이전트 상태 추적**<br>
  Claude Code의 컴팩션 이벤트를 구독해 `/compact` 실행 중에는 사이드바에 `Compacting`을 표시하고 완료 후 이전 상태로 복원합니다. 백그라운드 서브에이전트가 실행 중일 때는 완료로 성급히 오판하지 않고 작업 중 상태를 유지합니다.

- **세션 범위 제한 Hooks (Session-scoped Hooks)**<br>
  Hook이 `lmux-pittari` 터미널 탭 안에서만 동작하도록 제한해 외부 터미널이나 IDE에서 실행하는 에이전트에 영향을 주지 않으며, 기존 전역 Hook에서의 자동 마이그레이션을 지원합니다.

---

## lmux에서 이어받은 핵심 경험

- **네이티브 경량 설계**: Swift + libghostty 기반, Electron 없음. 가려지거나 최소화된 창은 렌더링을 멈춰 GPU 메모리를 반환하며, CI가 유휴/작업 시 CPU 예산을 엄격히 검사합니다.
- **종료·업데이트·재부팅 후에도 그대로 복원**: 워크스페이스, 분할 레이아웃, 디렉터리, Claude Code·Codex·Antigravity 세션을 자동으로 이어갑니다. 지난주에 닫은 워크스페이스도 `⇧⌘H` History로 되살릴 수 있습니다.
- **CLI를 래핑하지 않음**: Hook과 OSC 7501로만 상태를 감지하며 `claude`, `codex`, `agy` 자체를 건드리지 않습니다. `⇧⌘J`로 입력을 기다리는 에이전트로 즉시 이동합니다.
- **잘못 보낸 프롬프트 되돌리기 (Claude Code)**: 턴 위에 마우스를 올려 `×`로 되감기, `✎`로 수정 후 재전송, 전송 직후 토스트가 떠 있을 때 `⌘Z`로 바로 취소할 수 있습니다(세션 재시작 불필요).
- **원클릭 cmux 가져오기**: 테마, 폰트, 단축키, 열려 있는 워크스페이스와 세션을 한 번에 가져오며 Undo Import로 원복할 수 있습니다.
- **완성도 높은 한·중·일 입력기(IME) 지원**: 한글 음절이 깨지거나 밀리지 않으며 2셀 정렬, 조합 중 캐럿 표시, 방향키 처리, `⌃C` 동작이 모두 자연스럽습니다.

전체 기능은 **[모든 기능 보기](docs/features.md)**에서 확인할 수 있습니다.

---

## 설치

### 직접 다운로드 (macOS 14+, Apple Silicon)

[GitHub Releases](https://github.com/jamisliao/lmux-pittari/releases)에서 최신 `lmux-arm64.dmg`(또는 `.zip`)를 받아 열고 `lmux.app`을 `Applications` 폴더로 드래그하세요.

### 소스에서 빌드

[App/README.md](App/README.md)를 참고하세요.

---

## 일상 사용법 및 단축키

최초 실행 시 cmux 설정이 감지되면 가져오기를 제안하고, 이어서 Claude Code·Codex·Antigravity Hook 설치를 설정 파일 diff와 함께 안내합니다.

모든 기본 단축키는 Ghostty 설정 파일의 `keybind`로 재정의할 수 있습니다.

| 작업 | 단축키 / 방법 |
|---|---|
| 새 워크스페이스 | `⌘N` |
| 오른쪽 / 아래로 분할 | `⌘D` / `⇧⌘D` |
| 탭 / 워크스페이스 닫기 | `⌘W` / `⇧⌘W` 또는 사이드바 행 호버 시 `×` |
| 패널 안에 새 탭 | `⌘T` |
| 탭 전환 | `⇧⌘[` / `⇧⌘]`, `⌃1`–`⌃8`, `⌃9` (마지막) |
| 워크스페이스 전환 | `⌘1`–`⌘8`, `⌘9` (마지막), `⌃⌘[` / `⌃⌘]` |
| 워크스페이스 탭 트리 펼치기 | 사이드바 행의 펼침 화살표 클릭 |
| 워크스페이스 순서 변경 | 사이드바 행 드래그 |
| 패널 간 포커스 이동 | `⌘[` / `⌘]` |
| 포커스된 패널 확대 | `⇧⌘↩` |
| 좌측 사이드바 토글 | `⌘B` 또는 `⌃⌘S` |
| 우측 Inspector 토글 | `⌥⌘B` |
| 터미널 내 파일 프리뷰 (`.md` / `.html` / 텍스트) | 경로 `⌘`-click → 우측 사이드바 또는 새 탭 프리뷰 |
| 하단 글래스 독 (명령어 인계 / Inspector 터미널 / 세션 문서) | 중앙 하단 3아이콘 글래스 캡슐 클릭 |
| 입력을 기다리는 에이전트로 이동 | `⇧⌘J` |
| 읽지 않은 / 최근 알림 보기 | `⇧⌘U`, 종 아이콘, 또는 사이드바 하단 알림 바 끌어올리기 |
| 상태 수동 초기화 | 사이드바 행 우클릭 → **Clear Status** |
| 지난 세션 검색 (History) | `⇧⌘H` |
| 턴 복사 / 수정 후 재전송 / 삭제 | 턴 호버 → `⧉` / `✎` / `×` |
| 마지막 응답을 Markdown으로 복사 | `⌥⌘C` |
| 방금 보낸 프롬프트 취소 | 토스트가 떠 있는 동안 `⌘Z` |
| 스크롤백 검색 | `⌘F` |
| 설정 (테마, 폰트, Hooks 등) | `⌘,` |

---

## 벤치마크

Apple M2 Pro (macOS 27.3.1)에서 `lmux-pittari` 릴리스 빌드(`521-8735eea`, arm64)를 [scripts/BENCH.md](scripts/BENCH.md) 절차로 측정했습니다: **10 워크스페이스 × 2 패널 = 20개의 유휴 라이브 셸**, 15초 안정화 후 60초 샘플링, 각 3회 새로 실행한 중앙값 (`scripts/bench.sh --workspaces 10 --reps 3`).

| 지표 | 포그라운드 | 백그라운드 (`LMUX_HEADLESS_BACKGROUND=1`) |
|---|---:|---:|
| 앱 번들 크기 | 35.0 MB | 35.0 MB |
| 패널 / 라이브 셸 | 20 / 20 | 20 / 20 |
| 메모리 풋프린트 (중앙값, min–max) | **97 MB** (97–98 MB) | **79 MB** (79–80 MB) |
| 60초 평균 유휴 CPU (중앙값, min–max) | **0.16%** (0.09–0.25%) | **0.11%** (0.07–0.28%) |
| 실행 시간 (중앙값) | **0.56 s** | **0.58 s** |

프리뷰를 열기 전에는 `WKWebView`가 로드되지 않으며(`xpc_webkit = 0 MB`), 가려진 창은 GPU 메모리를 자동 해제합니다(97 MB → 79 MB). 하위 셸 프로세스는 [scripts/BENCH.md](scripts/BENCH.md) 기준에 따라 앱 합계에서 제외했습니다.

---

## 기여하기

모든 변경 사항은 다음 원칙에 따라 검토됩니다.

- **가벼움 최우선**: 일상적 가치보다 무게만 늘리는 기능은 제외합니다. 유휴 CPU 예산을 초과하는 PR은 CI에서 차단됩니다.
- **에이전트 CLI 비래핑**: Hook, Status Line Bridge, 에이전트가 직접 기록하는 파일만 사용하며 `claude`, `codex`, `agy` 자체를 수정하지 않습니다.
- **차분한 UI**: 이벤트당 알림 1회. 정말 사용자의 개입이 필요할 때가 아니면 화면이 깜박이지 않습니다.

오타 수정부터 새 모듈까지 환영합니다. 빌드 및 테스트 방법은 [CONTRIBUTING.md](CONTRIBUTING.md)를 참고하시고, 큰 기능 제안은 먼저 Issue를 열어 논의해 주세요.

---

## FAQ

**cmux의 포크인가요?**  
아니요. `lmux-pittari`는 [sooftware/lmux](https://github.com/sooftware/lmux)의 포크이며 Swift + libghostty 기반 네이티브 앱입니다. cmux 코드는 포함되어 있지 않습니다.

**Ghostty + tmux를 쓰면 되지 않나요?**  
Ghostty + tmux도 훌륭하지만, 에이전트 상태와 탭 트리를 보여주는 사이드바, 접이식 우측 Inspector(보조 터미널·실시간 프리뷰·Git Diff·텔레메트리·Ask 패널), 쿼터 초기화 카운트다운이 내장된 네이티브 HUD 푸터, 프롬프트 되감기, 재실행 시 자동 세션 복원은 제공하지 않습니다.

**어떤 AI 에이전트를 지원하나요? 다른 CLI도 되나요?**  
**Claude Code**, **Codex**, **Antigravity (`agy`)**를 퍼스트클래스로 지원합니다. 그 외 어떤 CLI든 OSC 7501 이스케이프 시퀀스(`printf '\e]7501;state=blocked:app=my-agent\e\\'`, [자세히 보기](docs/agents.md#any-agent-osc-7501))를 출력하면 상태 표시와 알림에 연동됩니다.

**Linux나 Windows도 지원하나요?**  
아니요. macOS 네이티브 AppKit / SwiftUI와 libghostty 기반으로 제작되었습니다.

**외부로 텔레메트리나 데이터를 전송하나요?**  
아니요. `lmux-pittari` 자체는 어떤 네트워크 요청도 보내지 않습니다(텔레메트리·크래시 리포트 없음). 푸터의 사용량과 초기화 정보도 모두 로컬 이벤트와 공식 CLI 출력에서 가져옵니다. 사용자가 직접 `.md` 또는 `.html` 프리뷰를 열었을 때만 해당 파일이 참조하는 외부 이미지나 스크립트를 macOS `WKWebView`가 불러옵니다. 디스크에 기록되는 항목과 삭제 방법은 [docs/features.md](docs/features.md#what-does-lmux-write-to-disk-and-how-do-i-remove-it)를 참고하세요.

---

## 감사의 말

- [sooftware/lmux](https://github.com/sooftware/lmux) ([@sooftware](https://github.com/sooftware)) — 이 포크의 뿌리이자 설계 토대이며, 원작자에 대한 존경을 담아 `lmux` 이름을 유지했습니다
- [Ghostty](https://github.com/ghostty-org/ghostty) 및 libghostty — 탄탄한 네이티브 터미널 렌더링 엔진
- [cmux](https://github.com/manaflow-ai/cmux) — 워크플로우와 레이아웃의 영감

<p align="center">
  잘못 보낸 프롬프트를 되살렸거나 멀티 에이전트 작업이 딱 알맞게 편해졌다면 Star로 응원해 주세요.<br><br>
  <a href="https://github.com/jamisliao/lmux-pittari"><img src="https://img.shields.io/github/stars/jamisliao/lmux-pittari?style=social" alt="Star lmux-pittari on GitHub"></a>
</p>

<sub>MIT. Not affiliated with cmux, Ghostty, Anthropic, OpenAI, or Google; their names are used only to describe what lmux-pittari works with. Third-party licenses are in <a href="App/THIRD_PARTY_NOTICES.md">THIRD_PARTY_NOTICES</a>, also shipped inside lmux.app.</sub>
