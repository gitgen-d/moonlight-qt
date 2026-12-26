# macOSでPCごとに外付けUSBキーボードを使い分ける

2つのMoonlightプロセスでHost A、Host Bに接続し、各PCに1台ずつ外付けキーボードを割り当てます。両方の配信が背面でも、専有中の通常キーを対応するPCだけに転送します。Mac操作には内蔵キーボードか専有対象外の別のキーボードを残してください。

初めて別のMacに導入する場合は [配布と導入](macos-keyboard-deployment.ja.md) から始めます。[開発記録](macos-keyboard-development.ja.md) に仕組みと調査結果、[テスト記録](macos-keyboard-testing.ja.md) に再現手順と検証の限界があります。

## モードを選ぶ

PC一覧で対象を右クリックし、**キーボード設定…** を開きます。未ペアリングでも設定を開けます。変更は保存後、次の配信から有効です。

| モード | 通常キーの扱い |
| --- | --- |
| 標準 | 初期値。従来のMoonlightのフォーカスとキャプチャ設定に従います。 |
| キーボード転送なし | その配信への通常キー転送を止めます。手前の配信を操作する一部のローカルショートカットは使えます。 |
| 専用キーボード | 選択した1台の専有に成功している間だけ、その入力を転送します。Mac由来の通常のSDLキーイベントは転送しません。 |

独立入力には**両PCとも専用キーボード**を選びます。専有に失敗した側は転送を止めます。一時停止・解除・障害時にはその機器のキーがMacに届くことがあります。機密情報を入力する前に手前のアプリと専有状態を確認してください。

## 初回登録

1. 専用ランチャーから改修版を1つ開き、対象PCを追加します。通常版と同じBundle IDなので、起動には固定パスを使います。PCの追加・削除・ペアリング変更は1プロセスで行います。
2. **専用キーボード → 入力監視の許可を確認** を押します。システム設定で許可する対象は改修版本体です。許可後に必要なら改修版を終了し、専用ランチャーから開き直します。
3. ダイアログ内を下にスクロールします。「macOSで登録情報を確認できません」と出ても、同梱と署名の確認に成功していれば初回の登録を試せます。本人が **ヘルパーを有効化…** を押します。登録はMac全体に反映されます。画面の「キャンセル」では解除されません。
4. **システム設定を開く** からバックグラウンド項目で対象を管理者が承認します。**状態を再確認** で登録済みになることを確認します。未承認または署名が不適合なら原因を調べます。
5. ヘルパー自身の入力監視が必要と出たら **Finderでヘルパーを表示** で実体を特定します。システム設定の「入力監視」の「＋」から追加する手順は [配布と導入](macos-keyboard-deployment.ja.md) を参照してください。

ヘルパーは登録後、必要なときに起動します。未登録時などに本体が通常権限で直接専有を試す経路もあります。「登録済み」や5秒テスト成功だけでは実際の専有元を判定できません。

## 2台の割り当てと日常の起動

1. 2台とも接続し、Host Aの設定で **更新** を押します。同型機はUSB位置と `#` の接続番号を目印に1行選びます。表示用の番号だけで永続的な識別はできません。
2. **入力を確認（5秒）** をクリックし、専有中の表示になったらHost Aに使いたい実機だけで1キー押します。入力内容は表示・記録・配信されません。無入力、キャンセル、画面を離れたときもテストが終了します。
3. 実機が一致したら呼び名を付け、**USBの個体IDで記憶する** と **同じキーボードの再接続時に自動で再開** をオフで保存します。Host Bにはもう一方を同じ方法で保存します。呼び名は表示用です。
4. 表示モードを「ウィンドウ」にし、Host AのDesktopを開きます。Finderで **Moonlight Keyboard Start** をもう一度開き、別プロセスでHost BのDesktopを開きます。両方のタイトルと入力先を確かめます。改修版同士は同じ専用設定を読みます。
5. USBの抜き差し、ハブの再認識、再起動後には接続番号が変わり得ます。対象の配信を切断し、一覧を更新して実物を再確認し、保存し直してください。毎回の手動選択でも構いません。

**同一シリアルでは一時指定を採用します。** 同じシリアルを返す2台を同時に列挙すると、専用設定に重複の印が残り、以後1台しかない場合にも個体IDを使いません。未検出の入れ替わりは判別できません。個体IDでの記憶と自動再開は、異なる一意なシリアルを持つ機器で明示的に選ぶ場合の機能です。

## 一時停止と終了

対象の配信を手前にし、すべての専用キーを離してから、**専有していないMac操作用キーボード**で操作します。

| 操作 | ショートカット |
| --- | --- |
| この配信だけ一時停止・再取得 | Control＋Option＋Shift＋K |
| 配信を切断 | Control＋Option＋Shift＋Q |
| ウィンドウと全画面を切り替え | Control＋Option＋Shift＋X |
| マウスキャプチャを切り替え | Control＋Option＋Shift＋Z |

フォーカスを外しても専有は続きます。離席前には両方を一時停止するか切断してください。ロックやスリープの検出には遅れがあり得ます。接続番号が変わった場合はKで再取得できません。

## 症状別の確認

| 状況 | 最初に確認すること |
| --- | --- |
| 一覧が空・グレー | 改修版本体への入力監視許可、再起動、外付けUSB接続、一覧の更新。Bluetoothや内蔵機器は対象外です。 |
| ヘルパー欄が見切れる | 黒いダイアログ内を下へスクロールします。初回は登録情報が見つからない表示でもボタンがあれば登録を試せます。 |
| 5秒テストがすぐ終わる | ボタン下の太字を読みます。本体とヘルパーで権限の判定が別です。 |
| 使用中 | 他プロセスのテスト・配信を確認します。一時停止してからやり直します。ロックファイルを手で消しません。 |
| 未接続・再指定が必要 | 同じポートでも再選択します。別機器への自動切り替えは行いません。 |
| 配信で入力できない | タイトル、保存先PC、ApolloのKeyboard Input、Windows側の入力先を確認します。5秒テストはネットワーク転送を試しません。 |
| 起動・登録が拒否される | 専用モード、署名元、配布評価、管理ポリシー、設定の所有者と権限を確認します。 |

独立したメディアキー、マウス、他用途のHIDインターフェースは専有の対象外になり得ます。逆にキーボードと同じインターフェースに同居する機能は専有中にMacで使えなくなる場合があります。配信中のすべての種類の入力に対する分離を保証する機能ではありません。

## ビルドと署名

### ソースから再現する場合

Qt 6.11.3 macOS Universal、Xcode 27.3、`moonlight-qt-deps` v26、Releaseで先行検証しました。依存物 `macOS-universal.zip` の検証時のSHA-256は `e7ba198c2fb7ffca87efe67afc323b93ed47f86b9879cb93861c7ed4a4c8fac7` です。サブモジュールを対象コミットに合わせ、Qtの `bin` をPATHに追加します。Qtの専用コピーで別途SDKが必要なMimer SQLドライバを配備対象から外します。

下記は依存物を `libs/mac` に用意した後のコンパイル例です。ビルド先は毎回新しくします。

```bash
set -euo pipefail
src="$HOME/Projects/moonlight-qt"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
build="$(mktemp -d /private/tmp/moonlight-build.XXXXXXXX)"
cd "$build"
qmake "$src/moonlight-qt.pro" CONFIG+=keyboard_portable QMAKE_APPLE_DEVICE_ARCHS="x86_64 arm64"
make -j6 release
app="$build/app/Moonlight.app"
test "$(plutil -extract MLKeyboardPortable raw -expect bool -o - "$app/Contents/Info.plist")" = true
```

DMGまで作る場合は、別の作業コピーのルートで `create-dmg` を用意し、`KEYBOARD_PORTABLE=1 bash scripts/generate-dmg.sh Release` を使います。依存物とビルド先を作り直します。`macdeployqt` の後に `scripts/build-keyboard-helper.sh` がLaunchDaemonとplistを組み込み、内側から署名します。専用CIと同じアドホック版を作る場合は署名・公証用の環境変数を設定しません。通常ビルドは専用モードを有効にしません。

### GitHub Actionsから取得する場合

対象forkの **Build** のpush実行から成功したmacOSジョブの `Moonlight-macOS-…` を選びます。`zDevDbgSyms-…` はデバッグ用です。PR版の `COMMIT.txt` はマージ用コミットになるので、作業ブランチの先端と混同しないでください。旧CI成果物には専用設定モードがない場合があるため、署名前に `MLKeyboardPortable` を確認します。

空の作業ディレクトリで、GitHub側で確認した `run_id`、`artifact_id`、完全な `commit` を使います。ダイジェストを展開前に照合します。

```bash
set -euo pipefail
repo=gitgen-d/moonlight-qt
branch=codex/macos-keyboard-routing
test "$(gh api "repos/$repo/actions/runs/$run_id" --jq '[.event,.head_branch,.head_sha]|join(" ")')" = "push $branch $commit"
api="repos/$repo/actions/artifacts/$artifact_id"
test "$(gh api "$api" --jq '[.workflow_run.id,.name,.expired]|map(tostring)|join(" ")')" = "$run_id Moonlight-macOS-${commit:0:6} false"
digest="$(gh api "$api" --jq .digest)"
gh api "$api/zip" > artifact.zip
test "sha256:$(shasum -a 256 artifact.zip | awk '{print $1}')" = "$digest"
unzip -q artifact.zip -d artifact
cd artifact
test "$(cat COMMIT.txt)" = "$commit"
shasum -a 256 -c SHA256SUMS
```

署名すると自分の署名元を信頼する権限をコードに与えます。対象コミットの `scripts/`、`docs/` と同梱スクリプト・ランチャー資材・手順書を照合し、出所が確かでない場合は止めます。DMGを読み取り専用でマウントし、通常版と同じ名前のアプリを開かずに検証します。

### 開発署名

開発環境で `security find-identity -v -p codesigning` をローカルに確認し、`identity` に有効なApple Development署名IDの完全な名前またはフィンガープリント、`src_app` にDMG内の `Moonlight.app` の絶対パスを設定します。個人情報を含むコマンド出力は共有しません。以下は成果物の展開先で一般ユーザーとして行います。

```bash
set -euo pipefail
umask 077
stage="$(mktemp -d /private/tmp/moonlight-sign.XXXXXXXX)"
app="$stage/Moonlight-Keyboard.app"
start="$stage/Moonlight Keyboard Start.app"
test "$(plutil -extract MLKeyboardPortable raw -expect bool -o - "$src_app/Contents/Info.plist")" = true
codesign --verify --deep --strict --all-architectures "$src_app"
bash ./sign-keyboard-app.sh "$src_app" "$app" "$identity"
bash ./build-keyboard-launcher.sh "$app" "$start"
codesign --force --options runtime --sign "$identity" "$start"
for bundle in "$app" "$start"; do
    codesign --verify --deep --strict --all-architectures "$bundle"
done
```

`sign-keyboard-app.sh` は入力を変更せず、新規コピーのQt、dylib、プラグイン、ヘルパー、本体を署名します。`build-keyboard-launcher.sh` は検証した本体のTeam IDを組み込んでUniversalのランチャーを作ります。生成直後はアドホック署名なので、上の手順ではランチャーにも開発署名します。入力不適合や失敗時には出力を起動せず、新規の出力先でやり直します。

[署名の検査とZIP作成](macos-keyboard-development.ja.md) と [別のMacへの導入条件](macos-keyboard-deployment.ja.md) を確認してください。開発署名は公証を含みません。通常版と共存させる場合、署名済みのInfo.plistに専用モードを後付けしたり、アプリ内に設定を置いたりしません。
