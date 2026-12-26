# macOSキーボード改修のテスト記録

[利用手順](macos-keyboards.ja.md) ／ [実装と調査記録](macos-keyboard-development.ja.md) ／ [別環境での導入手順](macos-keyboard-deployment.ja.md)

## 検証対象と追跡方法

**検証条件**　Moonlight 6.2.0ベース、macOS 27.3、Xcode 27.3、Qt 6.11.3、依存物v26、Universal Release、`CONFIG+=keyboard_portable`。Apple Developmentで署名した本体を一般ユーザーで実行し、SMAppServiceでLaunchDaemonを登録し、管理者が承認した。配信先はApolloのWindows PC 2台。同一シリアルの外付けUSBキーボード2台を転送用に使い、別の1台をmacOSの操作用に残した。

| 対象 | 実機結果との関係 |
| --- | --- |
| ビルド時のソース | 先行検証時は未コミットの本体変更があり、当時のCI成果物とは異なる。対応するソースは次の行を参照。 |
| [先行検証に対応するソース c82f642d](https://github.com/gitgen-d/moonlight-qt/commit/c82f642d5a49dcd82c0f9c314c0f780f053eec6b) | 検証に使った `app/` の変更10ファイルを、保存してあった未コミット差分と照合して記録した。ヘルパーのソースも含む。ビルド時の `scripts/build-keyboard-helper.sh` と `scripts/sign-keyboard-app.sh` は同コミット時点のもの。 |
| [設定異常時の追加修正 8ae6c6d7](https://github.com/gitgen-d/moonlight-qt/commit/8ae6c6d74cb640727ac74af0ac0f1e9e570819a0) | 実機確認後のコードレビューで見つかった空UUID、無効な設定値と許可フラグの処理。設定テストで再現・修正を確認した。修正版を実機の配信に再投入していない。 |
| ランチャーと配布候補 | 開発環境で実際に起動したランチャーは既存のarm64版。ソース、plist、アイコンを照合して追加した。後から同じ資材で作った開発署名済みUniversal版は静的検証まで。後続の初期化・ビルドスクリプトとCI変更も先行実機検証の対象外。 |

検証機の開発署名済みバイナリは配布しない。ビルド日時や署名を含むバイト単位の同一性を主張しない。後続PRや上流取り込みの検証では上記ソースと `git diff c82f642d5a49dcd82c0f9c314c0f780f053eec6b HEAD -- app scripts` で比較する。

## 実機の再現手順と結果

ホストと呼び名はHost A、Host Bに一般化した。テストはユーザーが物理キーを操作して目視した。入力文字、実機のUSB識別値、ペアリング情報は収集・共有しない。PC・Macのテストには空のメモ帳とテキストエディットを使い、ゲームは起動しない。

### 準備と専有経路

1. 通常版の設定を保護し、改修版の専用設定でPC 2台をペアリングする。Apolloの各クライアントにLaunch Apps、Keyboard Input、Mouse Inputがあることを確認する。設定変更中は改修版を1つだけ開く。
2. 転送用の2台を接続し、Mac操作用機器を残す。専用設定の表示モードは「ウィンドウ」。[登録手順](macos-keyboards.ja.md) を使い、本体とヘルパーの入力監視を確認する。実機更新時には旧版の重複履歴が通常版へ書かれないよう、旧版の設定画面を開く前に対象機器を1台だけにして登録を解除した。
3. それぞれ別の接続番号を選択し、**入力を確認（5秒）** で1台ずつ物理対応を確かめる。個体IDの記憶と自動再開はオフで各PCに保存する。Mac操作用機器は選択しない。
4. 登録の有無、デーモンの実行、実際の専有を区別する。必要な瞬間だけ `launchctl print system/io.github.gitgen-d.moonlight.keyboard` の状態とPIDをローカルで確認する。IORegistryで対象のUSB親に属するキーボードインターフェースのオープン元を調べ、ヘルパーPIDと一般ユーザーの本体PIDを区別する。起動ログだけでは専有元を確定できない。手動プローブの開始・終了ログにはキー値を載せない。生のログや機器情報を公開しない。

| 操作 | 期待 | 検証結果 |
| --- | --- | --- |
| 2台を同時に列挙 | 同一シリアルでも物理2台として扱う | 各2インターフェースが2行に集約され、各実機の5秒テストが成功 |
| 重複履歴とペアリングを更新前後で比較 | 通常版の設定に影響せず、専用設定で衝突を共有 | 通常版設定ファイルの内容・更新情報は不変。重複印は専用INI。既存2台のペアリングを維持 |
| 単体の5秒テスト中に無入力、次に押下 | タイムアウトと検出時に専有が外れる | 単体の先行試験で両方とも直後にMacの入力欄へ戻った |
| 2配信中の取得元を確認 | 2つの本体と1つの特権ヘルパーで独立専有 | 4インターフェースの取得元がヘルパーで、本体の直接取得は0。相互認証を必要とする実経路で転送を確認 |

### 1台、次に2台で配信する

| 順 | 再現操作 | 期待 | 検証結果 |
| --- | --- | --- | --- |
| 1 | Host AのDesktopで空のメモ帳に入力する | Aに届く | 成功 |
| 2 | Macのエディタを前面にしてA用を押す | Aだけに届きMacには届かない | 成功 |
| 3 | Aの配信を前面にし、未配信のB用を押す | Aに混入しない | 成功 |
| 4 | ランチャーで2プロセス目を開きA用の5秒テストを試す | 二重専有を拒否する | 「別のウィンドウで使用中」を確認 |
| 5 | BのDesktopとメモ帳を開き、Bを前面にして各機器から順に入力 | 各メモ帳だけに届く | 成功 |
| 6 | Macのエディタを前面にして2台同時に異なる通常キーを押す | 両方の配信が非アクティブでも混線せずMacにも漏れない | 成功 |
| 7 | AだけでShiftを保持し両方で英字入力、次にBだけでCtrlを保持して両方で選択動作を試す | 修飾効果が片側だけに出る | ShiftはAだけ、全選択はBだけ |
| 8 | Aで約2秒長押しし、押したままMacへフォーカスを移して離す | Aだけで繰り返し、解放で止まる | 成功。押しっぱなしなし |

### 停止・切断・再選択

| 順 | 再現操作 | 期待 | 検証結果 |
| --- | --- | --- | --- |
| 9 | Aを前面にしてMac操作用からControl＋Option＋Shift＋K、Macを前面にして両方を押す | Aの専有だけ解除、B継続 | A用はMac、B用はBだけ。再度KでAを再開 |
| 10 | すべて離してA用だけUSBから外し、B用で入力 | Aが別機器を取得しない | Aは未接続、Bだけに入力 |
| 11 | A用を同じポートへ戻す | 自動で専有しない | 接続番号が変わり、Aは未接続のまま |
| 12 | Aを前面にしMac操作用からControl＋Option＋Shift＋Q、Aだけ配信終了 | Bの配信と専有を維持 | B継続。Aの機器は既に未接続状態だった |
| 13 | Aの新番号を選び直し保存してDesktopを再開、Macを前面にして3台を順に押す | A、B、Macが独立 | 4インターフェース再専有。3台とも目的の入力先だけに届いた |

## 未確認事項と次の合格条件

- **両配信を終了した後、2台とも同時に通常のMac入力に戻るかは未確認**。両方が専有中の状態からBを先に切断し、B用だけがMacに戻りAが継続するかを確認する。次にAも切断し、2台がMacだけに入力し、再接続まで各PCに届かないことを確認する。
- **別のMacへの配布後の動作は未確認**。配布評価、起動、内蔵キーボードを除外した一覧、管理者承認、入力監視、専有元、上記の1〜13と両切断後の復帰を確認する。開発署名した候補は開発環境で配布評価が拒否された。[導入可否の判断](macos-keyboard-deployment.ja.md) を先に読む。
- ユーザー切り替え、ロック、スリープ、異常終了、長時間運用、突発的な通信断、全機種・全キーの振る舞いは未網羅。確認時は機密情報を入力しない。押下中の切断を試す場合は、テスト用の安全な画面と別のMac操作手段を確保する。

## 自動テスト

ルートで次を実行する。`run.sh` はコアの経路、接続実体、予約ポリシーを検査する。macOSではさらにXPC・署名拒否、模擬セッション、ヘルパーのビルド、アーキテクチャ、非特権起動拒否、ランチャーの構文、初期設定の上書き防止とUSBメタデータの列挙を検査する。物理キーの入力や専有、ヘルパー登録は行わない。

```bash
sh tests/keyboard-routing/run.sh
git diff --check
```

macOSでQt 6.11.3の `qmake` がPATHにある場合の例。テスト用のホームを一時領域に限定する。検証機では `HOME` だけを変更してもQtのロック先が実ユーザーの領域を指した。制限環境で初回ロックが失敗したため、テストプロセス内のCore Foundation用ホームも分けた。これは製品の起動方法ではない。

```bash
(
    set -euo pipefail
    qt="$(qmake -query QT_INSTALL_PREFIX)"
    t="$(mktemp -d /private/tmp/moonlight-test.XXXXXXXX)"
    export HOME="$t" CFFIXED_USER_HOME="$t" TMPDIR="$t"
    export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_QUICK_CONTROLS_STYLE=Basic
    export QML_IMPORT_PATH="$qt/qml" QML_DISK_CACHE_PATH="$t/qmlcache"
    for mode in portable standard; do
        flag=""
        if [ "$mode" = portable ]; then flag=-DMOONLIGHT_KEYBOARD_PORTABLE; fi
        c++ -std=c++17 -Wall -Wextra -F"$qt/lib" -I"$qt/lib/QtCore.framework/Headers" \
            -I"$qt/include" -framework QtCore -Wl,-rpath,"$qt/lib" $flag \
            tests/keyboard-routing/binding.cpp app/streaming/input/keyboardbinding.cpp -o "$t/$mode"
        "$t/$mode"
    done
    "$qt/bin/qmltestrunner" -input tests/keyboard-routing/qml -import "$PWD/tests/keyboard-routing/qml/imports"
)
```

- `binding.cpp` はホスト別設定の保存・復元、子プロセスの競合と異常終了、無効な許可フラグを検査する。専用モードでは2プロセスからの重複印追加、読み取り専用・消失・形式違いの設定、空UUIDも試す。
- `tst_KeyboardDialog.qml` は模擬キーボードで実際のダイアログを検査する。検証時は17件合格。設定テストは両モードで合格し、専用モードは複数回実行した。
- LinuxのQtテストは `.github/workflows/keyboard-routing.yml` を参照。BuildのIntelランナーではDMGをマウントして署名・構成・起動を検査する。CIは物理入力、Apple Development署名、実際の権限承認、ネットワーク転送、配布先での実機試験の代替にはならない。
- 結果を追記する際は日付、ソースの完全なSHA、未コミット差分の有無、ビルド指定、署名種別、OS、操作、期待値と観測値を記録する。生の証明書、ログ、設定、スクリーンショット、個体番号やキーの内容は載せない。
