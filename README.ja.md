# claude-usage-monitor

[English](README.md) | **日本語**

## 概要
Claude Code のプロンプト入力欄の上に **USAGE MONITOR** を表示する mod（プラグイン名: `usage-monitor`）です。

### screenshot
```
╭───────────────────────────────────────────────────────────────────────────────────╮
│ USAGE MONITOR           ■ account ■ this session ░ free [ x ]                    │
│ 5h [██████░░░░░░░░░░░░░░░░░░] 12.0% +3.1% ⟳ 4h51m                                │
│ 7d [█░░░░░░░░░░░░░░░░░░░░░░░]  4.0% +0.4% ⟳ 4d19h                                │
│ ul [████░░░░░░░░░░░░░░░░░░░░] 16.2%                                              │
│ ses 445.1k tok │ in 16.3k out 3.7k cache 425.0k │ cost $1.85 │ limit 161.7k / 1.0M │
╰───────────────────────────────────────────────────────────────────────────────────╯
```

![image](./assets/images/screenshot.png)

### 機能
- **5h / 7d**: アカウントのレート制限の使用率。バーのうち、マゼンタがこのセッションで使った分、シアンがそれ以外、暗い色のブロックが空き。右端はリセットまでの時間。
- **+x.x%**: このセッションで最初に読み取れた使用率からの増分（再起動すると 0 に戻ります。`/reload-plugins` では残ります。0.2.0 から更新した直後の最初だけ、0 から数え直します）。目安の値です。アカウント全体の使用率の増分なので、同じアカウントの別セッション・別端末の使用もその間は含まれます。枠がリセットされたあとは、新しい枠で最初に読み取れた使用率から数え直します。
- **ses**: このセッションの合計トークン（入力・出力・キャッシュ）と、in / out / cache の内訳、費用。トークンは本人の会話分だけを数え、サブエージェントの分は含みません。`cache` はキャッシュの読み込みと書き込みの合計です。`cost` は Claude Code が出すセッションの合計で、サブエージェントの分を含みます。
- **ul**（上限を指定しているとき）：上限に対する、このセッションのトークンの横棒と割合を、5h / 7d の行の下に 1 行で出します。数えるのは入力・出力・キャッシュ書き込みの合計です。割合は小数 1 桁で切り捨てて、その右に上限を灰色で続けます（例：`16.1% / 1.0M`）。色は切り捨てる前の割合で決まるため、表示が 80.0% でも橙になることがあります。使用量が 0 なら棒は空、使えば 1 マス以上出ます。100% 未満では、空きを必ず 1 マス残します。棒と割合は、80% 以下がマゼンタ、80% 超が橙、100% 超が赤です。サブエージェントの分は入らず、値はターンの終わりにだけ増えます。中断やエラーのターンは数えられないことがあります。接続先が使用量を返さないと 0.0% のままです（閉鎖環境での動きは未確認）。数えるのはこの会話だけで、複数の会話は合算しません。起動し直すと 0 に戻る想定です（`/clear`・`/resume` の後は未確認）。日や月の上限ではありません。
- **limit**（任意）：このセッションのトークンを上限に対する割合で、`limit 161.7k / 1.0M` のように、ses 行の後ろに続けて出します。上限は、セッションの中で `/usage-monitor limit 10M` と指定する（`/usage-monitor limit off` で解除、`/usage-monitor limit on` で解除する前の値に戻す（覚えた値がなければ環境変数の値に戻す）、`/usage-monitor limit` で確認）か、起動する前に環境変数 `CLAUDE_USAGE_SESSION_TOKEN_LIMIT` に入れる（例：`10M`、`1.5`）ことができます。単位は M だけ（1M = 1,000,000）で、どちらの方法も同じ読み方です。値は 1,000 トークン（`0.001`）以上、1,000M 未満です。両方あるときは、コマンドの指定が優先されます。数えるのは入力・出力・キャッシュ書き込みで、キャッシュ読み込みは含みません。80% を超えると橙、100% を超えると赤になります。読めない値のときは、1 行の注意を出します。コマンドの指定が、起動し直しや `/clear` の後に残るかは、まだ確認していません。
- サブスクリプションでない環境など、レート制限の値が取れない場合は「waiting for the first rate-limit reading…」と出ます。上限を指定しているときは、この文の代わりに `ul` の行が出ます。

## インストール

ターミナルの Claude Code セッションで次を入力します。`<owner>` は、このリポジトリ（`claude-usage-monitor`）を置いている GitHub のユーザー名または組織名に置き換えてください。

```
/plugin install usage-monitor --marketplace sgtao/claude-usage-monitor
```

`Add marketplace?` には `y`、続くスコープ選択は Enter（user スコープ）で進めます。ローカルのフォルダから入れる場合は、`<owner>/claude-usage-monitor` の代わりにクローンしたフォルダのパスを指定できます。

`/usage-monitor` でバンドの表示/非表示を切り替えられます（`[x]` でも隠せます）。

### クローン／tarball からインストール（`scripts/install.sh`）

リポジトリをクローン（または tarball を展開）したフォルダから、コピー先を選んでインストールできます。コピーしたあと `claude plugin marketplace add` と `claude plugin install` まで実行します。

```sh
bash scripts/install.sh                  # ユーザー: ~/.claude/plugins/claude-usage-monitor へコピー（user スコープ）
bash scripts/install.sh --project [DIR]  # リポジトリ: DIR(省略時はカレント)/.claude/plugins/claude-usage-monitor へコピー（project スコープ）
bash scripts/install.sh --target DIR     # 任意: DIR/claude-usage-monitor へコピー（user スコープ）
bash scripts/install.sh --uninstall      # このプラグインだけを外す（user。--project DIR / --target DIR も可）
bash scripts/install.sh --status         # 状態を表示（読み取りだけ）
bash scripts/install.sh --zip [FILE]     # Claude Desktop にアップロードする ZIP を作る（既定: dist/usage-monitor-<版>.zip）
```

| オプション | 意味 |
|---|---|
| `-y`, `--yes` | 確認なしで実行 |
| `--no-register` | コピーだけ行い、`claude` への登録はしない |
| `--dry-run` | 何も変更せず、実行内容だけ表示 |

- プラグインはコピー先から読み込まれます。インストール後にコピー先を移動・削除しないでください。
- `--uninstall` は、このプラグインの記録と登録を `claude` で外し、コピーしたファイルを消します（どの登録もそのフォルダを指していない場合だけ。`.git` のあるフォルダは消しません）。アカウントの版 `usage-monitor@synced` は消さず、消し方を表示します。
- Windows では `scripts\install.ps1` を、同じオプションで使えます（例：`powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Uninstall`）。Windows PowerShell 5.1 が必要です。Windows での実行はまだ確かめていません。

### Claude Desktop に ZIP でアップロードする

`bash scripts/install.sh --zip` で、`dist/usage-monitor-<版>.zip` ができます。中身は `claude-usage-monitor/` フォルダ 1 つです。Claude Desktop で Customize > Plugins > Add > Upload plugin を選び、この ZIP を指定します。手元の同じ名前のプラグインがあると、そちらが優先されます。反映には `/reload-plugins` か起動し直しが必要です。
- マーケットプレイス名 `claude-usage-monitor` の登録は 1 つだけです（user / project 共通）。既に別の登録元（GitHub など）で入れている場合は、実行前の表示で警告し、登録先が付け替わります。
- `--project` の設定は `<DIR>/.claude/settings.json` に絶対パスで書かれます。チームで共有する場合は、各自が `install.sh` を実行してください。
- 更新するときは、新しい内容を取得したうえで同じコマンドをもう一度実行し、`/reload-plugins` を入力します。

## 配り方・入れ方の詳しい手順（非エンジニア向け）

[docs/share-and-install-guide.md](docs/share-and-install-guide.md) に、配る人・使う人それぞれの手順、画面の見方、オフ・削除の方法、困ったときの対処をまとめています。

## 開発
開発中の確認用コマンドです。
- 設定とコードの形を検証し、テストでロジックを確かめ、実際に起動して画面の動きを見ます
- 形（validate）→ ロジック（test）→ 実際の動き（--plugin-dir）の順に確認します

```sh
claude plugin validate .
claude plugin test .
claude --plugin-dir .
```

### push 前の自動チェック（pre-push フック）

`git push` の前に、`claude plugin validate .` と `claude plugin test .` を自動で実行します。どちらかが失敗すると push は中止されます。チェックするのは作業ツリーではなく、push されるコミットの内容です。

```bash
bash scripts/setup-hooks.sh            # この clone で有効化（core.hooksPath = .githooks）
bash scripts/setup-hooks.sh --remove   # 無効化
git push --no-verify                   # 1 回だけ回避
```

- フックの設定は clone ごとに必要です（`.git/config` に書かれ、リポジトリには含まれません）。
- `claude` コマンドが PATH にない環境（GUI の Git クライアントなど）では、push が中止されます。

## ライセンス

[MIT](LICENSE)

---

🤖 Built with [Claude Code](https://claude.com/claude-code)
