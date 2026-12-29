<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <img src="assets/logo.svg" alt="lmux-pittari" width="240">
  </picture>
</p>

<h3 align="center">lmux-pittari — light mux, just right.</h3>

<p align="center">
  Claude Code・Codex・Antigravity (<code>agy</code>) と一日中向き合うための、軽量ネイティブ macOS 3ペイン・ターミナルワークベンチ。<br>
  原作者 <a href="https://github.com/sooftware">@sooftware</a> と <a href="https://github.com/sooftware/lmux">sooftware/lmux</a> への敬意を込めて <strong>lmux</strong> の名をそのまま残し、<br>
  <em>pittari</em>（ぴったり）—— 極限まで軽いコアの上に、日々のマルチエージェント開発で本当に必要な機能だけを、過不足なく備えました。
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
  <a href="README.md">English</a> | <a href="README.zh-TW.md">繁體中文</a> | 日本語 | <a href="README.ko.md">한국어</a>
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
    <img src="assets/screenshots/pittari-hero-light.png" alt="lmux-pittari 3ペイン Liquid Glass ワークベンチ" width="100%">
  </picture>
</p>

---

## なぜ lmux-pittari を作ったのか

最近のターミナルアプリは、内蔵ブラウザや SSH ワークスペース、何百もの設定項目を抱えてどんどん重くなっています。しかし、複数の AI エージェントを並行して動かしながら毎日開発するときに本当に必要なものは明確です。

- **省電力で軽快**。ワークスペースを十数個開いていても静かに待機すること。
- **各エージェントの状態・サブエージェントの進捗・クォータのリセットまでの残り時間**が、タブを行き来したり外部スクリプトを組み合わせたりせず一目でわかること。
- **エージェントが書いたドキュメントや Git Diff をさっと確認でき**、サブターミナルも必要なときだけ開いて中央の幅を圧迫しないこと。
- **コマンドの引き継ぎやファイルプレビューが安全かつ快適**で、外部のターミナルで動かしている CLI ツールには一切干渉しないこと。

[sooftware/lmux](https://github.com/sooftware/lmux) は、ネイティブ Swift + libghostty による素晴らしい軽量基盤を築いています。本プロジェクトでは原作者 [@sooftware](https://github.com/sooftware) への敬意を表して **lmux** の名称（および `lmux.app` / `lmux` CLI）を意図的に残しつつ、その軽快さを損なわずに日々のマルチエージェント開発に「ぴったり（pittari）」な体験を仕上げました。

---

## lmux-pittari の主な新機能

### 1. 右側 Inspector サイドバー（`⌥⌘B` でいつでも開閉）

プレビュー、Diff 確認、問い合わせ応答、コンパニオンターミナルを右パネルに集約。使うときだけ開き、ワンキーで閉じれば中央ターミナルへ即座にフル幅を返せます。

- **Inspector ターミナル（サイドバー・ターミナル）**<br>
  ワークスペースごとに右 Inspector 内で独立したサブシェルを起動できます（初期ディレクトリは中央ターミナルの作業ディレクトリを引き継ぎます）。中央を左右分割して長いファイルパスが折り返されるのを防ぎ、Inspector を閉じれば中央の幅が元に戻ります。再び開けば元のシェルと閉じていた間の出力がそのまま継続し、フォアグラウンドでジョブが実行中の場合は誤終了を防ぐ確認ダイアログを表示します。

- **デュアルトラック・ライブファイルプレビュー（Markdown / Mermaid / HTML / プレーンテキスト）**<br>
  ターミナル上のプレビュー可能なファイルパス（相対パス、`docs/design.md:12` のような `:行番号` 付き、OSC 8 リンクに対応）を `⌘`-click するとカーソル位置にメニューが表示されます。先頭行で解決済みのフルパスを確認でき、**右サイドバーでライブプレビュー**・**新しいタブでプレビュー**・**デフォルトアプリで開く**・**Finder で表示**・**パスをコピー**から選べます。
  - **Markdown**：見出し、テーブル、リスト、引用、Callout（`> [!NOTE]` など）、相対パスの画像、さらに **オフライン Mermaid 図のレンダリング**に対応。アプリ／macOS のライト・ダーク外観に自動追従し、埋め込み HTML タグは実行せずテキストのまま表示します。
  - **HTML**：同フォルダ内の CSS・画像や外部 CDN スクリプトを読み込め、エージェントが生成したレポートやプロトタイプの確認に最適です。Cookie やストレージは保持せず、閉じると消去されます。
  - **プレーンテキスト**：macOS がテキストと判定するファイル（`.txt`、`.sh`、`.yaml`、`.json`、`.log`、`.py` など）を等幅フォントで折り返し表示し、**一切実行しません**（実行権限のあるシェルスクリプトも閲覧専用）。
  - **自動リロード（Live Reload）**：ファイルのあるディレクトリごと監視するため、一時ファイル経由の原子的な上書き保存にも追従。スクロール位置を保ったまま自動更新されます。オプトイン設計のため、プレビューを開くまで `WKWebView` は起動しません。

- **セッションドキュメント（Session Documents）**<br>
  現在のセッションに関連するドキュメントを一覧表示し、クリックひとつでライブプレビューへ切り替えられます。

- **コンテキスト要約（Workspace Digest）**<br>
  オンデバイスの Apple Intelligence で会話チャンクを段階的に要約し、`/clear` をまたぐワークスペース単位の進捗サマリーを生成します。バックグラウンドの Git 状態は下部フッターにリアルタイム反映されます。

- **アクティビティ＆テレメトリ（Activity & Telemetry）**<br>
  Tool Call のリアルタイムストリーム、バックグラウンドのサブエージェントの状態・経過時間・トークン使用量、Prompt Cache ヒット率、推定コスト、クォータ詳細を確認できます。

- **Inspector Ask パネル＆エージェント CLI（`lmux ask`、`lmux inspector`、Worker Tab）**<br>
  `lmux ask` で駆動するネイティブ SwiftUI 確認パネル（トークン消費ゼロのローカル脈絡と Diff 引用対応）に加え、ワークスペース限定の `lmux inspector` 制御と、パスワード入力保護付きの単層バックグラウンド **Worker Tab**（`lmux new-tab --background`、`wait`、`read`、`send`、`close`）を備えています。

<p align="center">
  <img src="assets/screenshots/pittari-inspector-dark.png" alt="lmux-pittari 右 Inspector アクティビティ・クォータ・テレメトリパネル" width="100%">
</p>

---

### 2. 下部ガラスカプセル＆ネイティブ Agent HUD フッター

- **ネイティブ Agent HUD フッター（Claude Code・Codex の使用量とリセットカウントダウンを標準サポート）**<br>
  ウィンドウ下部にグループ化されたガラスカプセルを配置し、現在のターミナルタブの**状態・経過時間・モデル名・実行中サブエージェント数・Context Window 使用量・Git ブランチ概要**を表示。公式の使用量とリセット情報もネイティブに統合しています。
  - **Claude Code**：透過的な Status Line Bridge 経由で公式テレメトリを取得（既存の Claude HUD／status line 設定と出力はそのまま維持）し、**公式 Context 使用量、5時間・週間（7日）クォータ使用率、リアルタイムのリセットカウントダウン**を表示。期限到来時は「更新待ち」を示し、次の有効なレポート受信で自動更新します。
  - **Codex**：ローカルの rollout とアカウント制限情報をネイティブに読み取り、**週間クォータ使用率とリセットカウントダウン**をクォータグループごとに正確に表示します。
  - **イベント駆動・ポーリングゼロ**：イベント到着時のみデータを更新し、カウントダウンや経過時間は描画クロックのみで進行。余計なバックグラウンドプロセス起動やファイル再読込、ネットワーク通信は一切行いません。ウィンドウ幅が狭いときは優先度の低い項目から自動で折り畳み、状態・モデル・クォータカウントダウンを保ちます。
  - フッター上の各指標をクリックすると、対応する右 Inspector のタブへ直接ジャンプできます。

- **Session Command Dock（中央ターミナル下部の3アイコン・ガラスカプセル）**<br>
  - **コマンド引き継ぎ（Command Handoff）**：Claude Code の返答から `lmux-command` コードブロックや `## Beat Handoff` の `next:` を自動抽出。貼り付け可能なコマンドが1件のときはワンクリックで空のシェルへ安全に下書き入力（自動実行はしません）、複数件のときはカード一覧から直接貼り付け／コピーできます。
  - **Inspector ターミナルショートカット**：ワークスペースのシェルを保持したまま右 Inspector のターミナルタブへ即切り替え。
  - **セッションドキュメントショートカット**：右 Inspector のドキュメントタブを開いてすぐプレビューできます。

<p align="center">
  <img src="assets/screenshots/pittari-hud-dock-dark.png" alt="lmux-pittari 下部 Agent HUD フッターと Session Command Dock ポップオーバー" width="100%">
</p>

---

### 3. Apple Liquid Glass 3ペイン・ワークベンチ＆左サイドバー

- **2テーマの Apple Liquid Glass デザインシステム**<br>
  ライトの **High-Key Crystal** とダークの **Obsidian Midnight** の2テーマを搭載し、中央タイトルバーに情報カプセル（ステータスランプ、ワークスペース名、Git ブランチ、ディレクトリ）を配置。リサイズ中は自動的にドラッグ時の描画負荷軽減が働き、macOS の「透明度を下げる」「視差効果を減らす」にも対応しています。

- **サイドバー・タブツリー（Sidebar Tab Tree）**<br>
  ワークスペースを角丸ガラスカードで表示し、状態フィルタと展開矢印を装備。展開すれば配下の全タブの種類（ターミナル／プレビュー）、タイトル、各エージェント状態を一目で確認でき、クリックで切り替えやクローズが可能です。

- **サイドバー通知バー（Notification Bar）**<br>
  左サイドバー下部に常駐するリサイズ可能な通知バー。直近の通知をガラスカード（タスク名・ワークスペース・メッセージ要約）で一覧表示し、現在フォーカス中のタブからの最新通知をハイライトします。

---

### 4. マルチエージェントへのファーストクラス対応（Claude Code / Codex / Antigravity）

- **Antigravity (`agy` CLI) の完全統合**<br>
  Claude Code・Codex と同等のライフサイクル Hook、サイドバー＆フッター状態追跡、入力待ち通知、再起動時の会話復元（`agy --resume`）に対応。`~/.gemini/config/hooks.json` にある既存のカスタム Hook とも問題なく共存します。

- **より精密なエージェント状態追跡**<br>
  Claude Code のコンパクションイベントを購読し、`/compact` 実行中はサイドバーに `Compacting` を表示、完了後に元の状態へ戻します。バックグラウンドのサブエージェントが稼働中の間は進行中状態を維持し、早すぎる完了誤判定を防ぎます。

- **タブ単位のセッション限定 Hooks（Session-scoped Hooks）**<br>
  Hook の適用範囲を `lmux-pittari` 内のターミナルタブに限定し、外部ターミナルや IDE 上で動かすエージェントへ影響を与えません。従来のグローバル Hook からの自動移行も備えています。

---

## lmux から受け継いだコア体験

- **軽量ネイティブ**：Swift + libghostty、Electron 不使用。非表示・最小化・背面のウィンドウは描画を止めて GPU メモリを解放し、CI でアイドル／稼働時の CPU 予算を厳格に監視します。
- **終了・アップデート・再起動後も元通り**：ワークスペース、分割、ディレクトリ、Claude Code・Codex・Antigravity のセッションを自動復元。先週閉じたワークスペースも `⇧⌘H` の History から呼び戻せます。
- **CLI をラップしない**：Hook と OSC 7501 だけで状態を監視し、`claude`・`codex`・`agy` 本体の挙動を変えません。`⇧⌘J` で応答待ちのエージェントへ即ジャンプできます。
- **誤送信したプロンプトの取り消し（Claude Code）**：ターンにホバーして `×` で巻き戻し、`✎` で編集して再送信、送信直後のトースト表示中なら `⌘Z` で元に戻せます（セッション再起動不要）。
- **ワンクリックで cmux から移行**：テーマ、フォント、キーバインド、開いているワークスペース／セッションを一括インポート（Undo Import で元に戻せます）。
- **快適な日本語・中国語・韓国語 IME 対応**：変換中のキャレット位置、全角幅の整列、矢印キーの IME 優先、`⌃C` の正常動作をしっかり確保しています。

すべての機能は **[機能一覧](docs/features.md)** をご覧ください。

---

## インストール

### ダウンロード（macOS 14+、Apple Silicon）

[GitHub Releases](https://github.com/jamisliao/lmux-pittari/releases) から最新の `lmux-arm64.dmg`（または `.zip`）をダウンロードし、`lmux.app` を `Applications` フォルダへドラッグしてください。

### ソースからビルド

[App/README.md](App/README.md) を参照してください。

---

## 日常の使い方とショートカット

初回起動時、cmux 設定が見つかった場合はインポートを提案し、続いて Claude Code・Codex・Antigravity の Hook 導入を設定ファイルの diff 付きで案内します。

すべてのデフォルトショートカットは Ghostty 設定ファイルの `keybind` で上書き可能です。

| 操作 | ショートカット / 方法 |
|---|---|
| 新規ワークスペース | `⌘N` |
| 右 / 下に分割 | `⌘D` / `⇧⌘D` |
| タブ / ワークスペースを閉じる | `⌘W` / `⇧⌘W`、またはサイドバー行ホバー時の `×` |
| ペイン内に新規タブ | `⌘T` |
| タブ切り替え | `⇧⌘[` / `⇧⌘]`、`⌃1`–`⌃8`、`⌃9`（最後） |
| ワークスペース切り替え | `⌘1`–`⌘8`、`⌘9`（最後）、`⌃⌘[` / `⌃⌘]` |
| ワークスペースのタブツリー展開 | サイドバー行の展開矢印をクリック |
| ワークスペースの並び替え | サイドバー行をドラッグ |
| ペイン間のフォーカス移動 | `⌘[` / `⌘]` |
| フォーカス中ペインのズーム | `⇧⌘↩` |
| 左サイドバーの表示 / 非表示 | `⌘B` または `⌃⌘S` |
| 右 Inspector の表示 / 非表示 | `⌥⌘B` |
| ターミナル内のファイルプレビュー（`.md` / `.html` / テキスト） | パスを `⌘`-click → 右サイドバーまたは新規タブでプレビュー |
| 下部ガラスドック（コマンド引き継ぎ / Inspector ターミナル / ドキュメント） | 中央下部の3アイコン・ガラスカプセルをクリック |
| 対応待ちのエージェントへジャンプ | `⇧⌘J` |
| 未読 / 最近の通知を確認 | `⇧⌘U`、ベルアイコン、またはサイドバー下部の通知バーを引き上げる |
| ステータスを手動リセット | サイドバー行を右クリック → **Clear Status** |
| 過去セッションを検索（History） | `⇧⌘H` |
| ターンのコピー / 編集して再送 / 取り消し | ターンにホバー → `⧉` / `✎` / `×` |
| 直前の返答を Markdown でコピー | `⌥⌘C` |
| 送信直後のプロンプトを取り消す | トースト表示中に `⌘Z` |
| スクロールバック内を検索 | `⌘F` |
| 設定（テーマ、フォント、Hooks など） | `⌘,` |

---

## ベンチマーク

Apple M2 Pro（macOS 27.3.1）上で `lmux-pittari` リリースビルド（`521-8735eea`、arm64）を [scripts/BENCH.md](scripts/BENCH.md) の手法で計測：**10 ワークスペース × 2 ペイン = 20 ライブアイドルシェル**、15 秒待機 + 60 秒サンプリング、各 3 回新規起動の中央値（`scripts/bench.sh --workspaces 10 --reps 3`）。

| 指標 | フォアグラウンド | バックグラウンド（`LMUX_HEADLESS_BACKGROUND=1`） |
|---|---:|---:|
| アプリサイズ | 35.0 MB | 35.0 MB |
| ペイン数 / ライブシェル | 20 / 20 | 20 / 20 |
| メモリフットプリント（中央値, min–max） | **97 MB** (97–98 MB) | **79 MB** (79–80 MB) |
| 60 秒平均アイドル CPU（中央値, min–max） | **0.16%** (0.09–0.25%) | **0.11%** (0.07–0.28%) |
| 起動時間（中央値） | **0.56 s** | **0.58 s** |

プレビューを開くまで `WKWebView` は起動せず（`xpc_webkit = 0 MB`）、背面ウィンドウは GPU メモリを自動解放します（97 MB → 79 MB）。子シェルプロセスは [scripts/BENCH.md](scripts/BENCH.md) に従いアプリ合計から除外しています。

---

## コントリビューション

すべての変更は次の原則に照らして確認されます。

- **軽さ最優先**：日常的な価値より重さが増す機能は採用しません。アイドル CPU 予算を超える PR は CI で失敗します。
- **エージェント CLI をラップしない**：Hook・Status Line Bridge・エージェント自身が書き出すファイルのみを利用し、`claude`・`codex`・`agy` 本体は改変しません。
- **落ち着いた UI**：1イベント1通知。本当にユーザーの対応が必要なとき以外は画面を点滅させません。

タイポ修正から機能改善まで歓迎します。ビルドとテスト方法は [CONTRIBUTING.md](CONTRIBUTING.md) をご覧ください。大きな新機能の提案は先に Issue を立ててください。

---

## FAQ

**cmux のフォークですか？**  
いいえ。`lmux-pittari` は [sooftware/lmux](https://github.com/sooftware/lmux) のフォークであり、Swift + libghostty 製のネイティブアプリです。cmux のコードは含まれていません。

**Ghostty + tmux ではだめなのですか？**  
Ghostty + tmux も素晴らしい環境ですが、各エージェントの状態とタブツリーが見えるサイドバー、開閉式の右 Inspector（サブターミナル・ライブプレビュー・Git Diff・テレメトリ・Ask パネル）、クォータのリセットカウントダウン付きネイティブ HUD フッター、プロンプト巻き戻し、再起動後の自動セッション復元までは揃いません。

**対応している AI エージェントは？他の CLI でも使えますか？**  
**Claude Code**、**Codex**、**Antigravity (`agy`)** をファーストクラスでサポートしています。他の CLI も OSC 7501 エスケープシーケンス（`printf '\e]7501;state=blocked:app=my-agent\e\\'`、[詳細](docs/agents.md#any-agent-osc-7501)）を出力するだけで状態表示と通知に対応できます。

**Linux や Windows には対応していますか？**  
いいえ。macOS ネイティブの AppKit / SwiftUI と libghostty 上に構築されています。

**テレメトリや外部通信は行いますか？**  
いいえ。`lmux-pittari` 本体はネットワーク通信を一切行いません（テレメトリやクラッシュレポートもなし）。フッターの使用量やリセット情報はすべてローカルイベントと公式 CLI 出力から取得しています。明示的に `.md` または `.html` プレビューを開いた場合のみ、そのファイルが参照する外部画像やスクリプトを macOS `WKWebView` が読み込みます。ディスクへの書き込み内容と削除方法は [docs/features.md](docs/features.md#what-does-lmux-write-to-disk-and-how-do-i-remove-it) をご覧ください。

---

## 謝辞

- [sooftware/lmux](https://github.com/sooftware/lmux)（[@sooftware](https://github.com/sooftware)）—— 本フォークの原点であり設計基盤。原作者への敬意を込めて `lmux` の名をそのまま残しています
- [Ghostty](https://github.com/ghostty-org/ghostty) と libghostty —— 強力なネイティブ・ターミナルエンジン
- [cmux](https://github.com/manaflow-ai/cmux) —— レイアウトとワークフローの着想源

<p align="center">
  誤送信したプロンプトを救ったり、日々のマルチエージェント開発が「ぴったり」快適になったら、ぜひ Star で応援してください。<br><br>
  <a href="https://github.com/jamisliao/lmux-pittari"><img src="https://img.shields.io/github/stars/jamisliao/lmux-pittari?style=social" alt="Star lmux-pittari on GitHub"></a>
</p>

<sub>MIT. Not affiliated with cmux, Ghostty, Anthropic, OpenAI, or Google; their names are used only to describe what lmux-pittari works with. Third-party licenses are in <a href="App/THIRD_PARTY_NOTICES.md">THIRD_PARTY_NOTICES</a>, also shipped inside lmux.app.</sub>
