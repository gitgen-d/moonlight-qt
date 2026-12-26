# macOSキーボード改修の開発記録

[使い方・ビルド](macos-keyboards.ja.md) ／ [検証記録と対象ソース](macos-keyboard-testing.ja.md) ／ [配布と導入](macos-keyboard-deployment.ja.md)

## 要件と到達点

接続先ごとに別のMoonlightプロセスを使い、2台の物理USBキーボードをそれぞれ別のWindows PCへ転送する。両配信が背面でも入力でき、専有中の通常キーはMacや他方に届かず、解除後はMacに戻ることが必須である。内蔵または別の1台はMac操作用に残す。

先行検証で同一シリアルの2台を分離できたため、**現在のUSB接続を手動で選ぶ方式を採用した**。起動のたび、抜き差し、再起動、必要に応じてスリープ復帰後に選び直してよい。永続識別、自動復帰の拡張、USBポートの固定、ファームウェア変更は不要。キーの自動生成・マクロは目的に含めない。未確認の機器に入力を送るより転送を止める。

以下の「実測」は開発環境での観察、「実装」はコードから確認できる動作、「判断」は採用理由、「未確認」は実機での裏付けがない範囲を示す。実機での成功は全OS・全キーボードへの保証ではない。ファイル名だけの記載は原則 `app/streaming/input/` 配下を指す。

## 入力をどこで分けるか

```mermaid
flowchart LR
  A[外付け A] -->|USB| H[LaunchDaemon 1個]
  B[外付け B] -->|USB| H
  H -->|専有 A の XPC 接続| ClientA[Moonlight 1]
  H -->|専有 B の XPC 接続| ClientB[Moonlight 2]
  ClientA -->|配信入力| HA[Host A]
  ClientB -->|配信入力| HB[Host B]
  K[内蔵など] --> OS[macOS]
  ClientA --- P[専用 INI]
  ClientB --- P
```

ヘルパー経由で成功した構成を図示した。どのPCへ送るかは本体が決める。ヘルパーにホスト名やペアリング情報を渡す必要はない。

### 1. 入力監視と排他専有

**症状と判断**　アプリがキーイベントを受け取れることだけでは、同じ入力がMacにも届く可能性が残る。入力監視は許可の確認、専有は選択したデバイスを排他的に開けたかの確認に分けた。`mackeyboard.cpp` の本体側 `CGPreflightListenEventAccess`、ヘルパー側 `IOHIDCheckAccess` と `Capture::open` の戻り値を個別に追う。許可表示だけで成功とせず、Macのエディタを手前にして通常キーの入力先を確認する。

### 2. IOHIDDeviceを開く範囲

**実装**　`Inventory::scan` はIORegistryからGeneric DesktopのKeyboard、USB接続、実在するUSB親を確認し、内蔵扱いを除外する。一覧の取得では全機器を開かない。選択した実体に属する各キーボードインターフェースだけを `IOHIDDeviceOpen` と `kIOHIDOptionsTypeSeizeDevice` で開く。一部で失敗したら取得済み分も解放する。入力値と取り外しのコールバックは専用のRunLoopモードで処理し、終了時にスケジュール解除・closeする。独立したメディアキーや他用途のインターフェースまでは保証しない。

根拠はmacOS SDK `IOKit.framework/Headers/hid/IOHIDDevice.h` の `IOHIDDeviceOpen` と [IOHIDDeviceOpen](https://developer.apple.com/documentation/iokit/1588670-iohiddeviceopen) を参照。

### 3. 一般ユーザーと特権の境界

**実装**　`keyboardhelper.mm` の `KeyboardSource::open` は、登録済みならXPCを使う。未登録・登録情報なし・非対応・署名不適合・未同梱では一般ユーザーとして同じ排他取得を試せる。承認待ち、XPCの失敗や切断後には直接取得へ切り替えない。共有入力への切り替えもしない。特権が必要な場合に昇格する範囲はUSB専有とその入力配送に閉じた。本体、GUI、ネットワークと設定管理は一般ユーザーのままにする。

**実測**　登録後の同時配信ではLaunchDaemonが4インターフェースを開き、2つの本体の直接取得はなかった。判定方法は検証記録を参照。

### 4. SMAppServiceの採用

**判断**　macOS 13以降の [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) でアプリ内のLaunchDaemonを登録・解除でき、システム設定の管理者承認に対応できる。GUIの明示的な操作で登録する。PCの設定保存とは別で、Mac全体に影響する。常時rootでGUIを動かす必要はない。[登録と承認の仕様](https://developer.apple.com/documentation/servicemanagement/smappservice/register%28%29)

### 5. 登録、起動、停止

**実装**　`scripts/build-keyboard-helper.sh` が `Contents/Library/LaunchDaemons/` にplist、`Contents/Library/LaunchServices/` に実行ファイルを置く。ラベルは `io.github.gitgen-d.moonlight.keyboard`。`BundleProgram` はアプリ内の相対パス。`MachServices` 宛ての接続要求でlaunchdが起動する。登録済みでもプロセスが常時見えるとは限らない。`keyboarddaemon.mm` は一般ユーザーや署名条件を満たさない起動を終了コード77で拒否する。予約がない状態で最終使用から30秒を超えると、10秒周期の確認で終了する。登録解除とは別である。

### 6. XPCの相互認証と配送

**実装**　`keyboardxpc.h` の `peerRule` は自分自身の署名を検証し、信頼できるTeam IDから相手への条件を生成する。本体は `NSXPCConnectionPrivileged` と `setCodeSigningRequirement:`、デーモンは `setConnectionCodeSigningRequirement:` を設定してから接続を開始する。クライアント申告のPID・Team IDを信頼しない。接続元の実効UIDと現在のコンソールUIDを照合する。登録したユーザーだけに固定する方式ではない。

**制限と確認**　1接続につき1回の `claim`、1台、同時に1個の読み取り要求。`keyboardleasepolicy.h` が形式、重複、UID、同時最大8予約を検査する。ヘルパーが再列挙し、空でない配送の直前にもUID・予約・許可を確認する。1バッチは最大256バイト。手動テストでは最初の押下の有無だけを返す。`tests/keyboard-routing/xpc.mm` と `helper-session.mm` は拒否経路・模擬機器の検査で、実機の認証成功は別に確認する。SDK `Foundation.framework/Headers/NSXPCConnection.h` の両APIはmacOS 13以降。

### 7. 署名で検査する条件

| 層 | 確認内容 |
| --- | --- |
| 本体とヘルパー | Appleの署名チェーン、固定の識別子 `com.moonlight-stream.Moonlight` と `io.github.gitgen-d.moonlight.keyboard`、同じ証明書組織単位に由来するTeam ID |
| XPCの双方 | `com.apple.security.get-task-allow`、`com.apple.security.cs.disable-library-validation`、`com.apple.security.cs.allow-dyld-environment-variables` がいずれも**存在しない**こと。falseでも存在すれば条件を満たさない |
| ビルドと静的検査 | 開発署名スクリプトで `--options runtime` を指定し、アーキテクチャ別にCodeDirectoryのruntimeフラグを確認。Hardened Runtimeの指定はXPCの条件式とは別に確認する |

アドホック署名では署名元の識別と相互認証を満たせない。`codesign --verify --deep --strict --all-architectures` は束全体の静的検査で、両スライスの存在、TCC、登録、通信、Gatekeeper評価は別の検査を要する。[TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

## 署名が通るまで

### 8. Personal Teamで実証した範囲

**実測**　Xcodeで作成したApple Development証明書で一時Cプログラムとアプリを署名した。開発機では本体とヘルパーの検証、GUIからの登録、管理者承認、XPC経由の同時専有まで成功した。配布先での信頼、他端末での登録、公証には別の条件がある。無料アカウントのプロビジョニングプロファイルの7日制限を、プロファイルのないこのmacOSビルドの動作期限にそのまま当てはめる根拠はない。[アカウントの制限](https://developer.apple.com/help/account/basics/about-your-developer-account)・[TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)

### 9. WWDR G3中間証明書

**症状**　有効期間内の証明書があっても `unable to build chain to self-signed root` と `errSecInternalComponent` が出た。**調査と処置**　リーフの発行者、G3の発行元、期限、公開証明書のダイジェストを確認した。検証機ではXcode同梱の `DVTFoundation.framework/Resources/AppleWWDRCA-2030.cer` が対象だった。必要な中間証明書を署名時に利用できない状態に対して、本人の承認後に検証済みのG3をユーザーのログインキーチェーンに1件追加し、署名が成功した。

**判断**　この環境ではG3を署名側で利用可能にすることで解決した。別端末で同じ警告が出た場合も登録先、検索対象、有効期限、独自の信頼設定を先に確認する。ファイル名やエラーだけで同じ原因と決めない。証明書の強制信頼、既存証明書の削除・失効、キーチェーンの初期化は不要だった。[WWDRの用途と世代](https://developer.apple.com/help/account/certificates/wwdr-intermediate-certificates)・[Appleの公開証明書](https://www.apple.com/certificateauthority/)

### 10. Matching identitiesが1件でValidが0件

**切り分け**　通常のログインセッションのTerminalで `security find-identity -p codesigning` と `security find-identity -v -p codesigning` を比較する。前者の一致は証明書と対応する鍵の組が見つかったことを示すが、有効な署名IDとして使えることや秘密鍵アクセスの許可までは示さない。`security list-keychains -d user`、キーチェーンアクセスの「自分の証明書」、期限、発行者を確認する。鍵を出力する必要はない。[TN3161](https://developer.apple.com/documentation/technotes/tn3161-inside-code-signing-certificates)

### 11. verify-certが成功しても署名できない

**実測**　`security verify-cert -L -v -p codeSign` の個別検証で信頼できても、同じ時点で実行ファイルの署名は失敗した。前者は証明書の評価、後者は署名IDの選択、チェーンの構成と秘密鍵による署名を伴う。どの内部キャッシュや探索順序に差があったかは未確定。鍵の許可ダイアログが出ないことだけでも原因は決まらない。

**再確認**　開発環境で `identity` に有効な署名IDを指定し、作業用の最小バイナリだけを使う。

```bash
set -euo pipefail
tmp="$(mktemp -d /private/tmp/moonlight-sign-test.XXXXXXXX)"
printf '%s\n' 'int main(void){return 0;}' | xcrun clang -x c - -o "$tmp/test"
codesign --force --options runtime --sign "$identity" "$tmp/test"
codesign --verify --strict --verbose=2 "$tmp/test"
```

### 12. エージェント環境と通常のTerminalで件数が違う

**実測**　制限環境では証明書探索が失敗し、IDが0件と見えた。通常のログインセッションのTerminalでは一致が1件だった。**対処**　同じログインユーザー・GUIセッション・キーチェーン検索リストで、必要な照会だけを許可して比較する。制限環境の0件だけから再発行を判断しない。署名検査で使った生ログには個人情報が含まれ得る。[Apple DTSのerrSecInternalComponent切り分け](https://developer.apple.com/forums/thread/712005)

## 起動、権限、設定

### 13. TCCと起動元への帰属

**症状**　本体を入力監視に追加して再起動してもUSB欄がグレーだった。要求を出したプロセスだけを見ると本体に見えたが、OSの判定対象を確認すると旧起動プログラムに帰属していた。**判断**　権限をTerminalや開発ツールに広げず、Launch Servicesで本体を直接起動する方針にした。新方式では判定対象が本体に変わり、権限表示とUSB一覧も正常化した。TCCの帰属はOSの判断に依存し、すべての起動方式で同じ結果になる保証はない。[Apple DTSのresponsible codeの説明](https://developer.apple.com/forums/thread/678819)

### 14. 専用ランチャーと専用設定モード

**経緯**　旧方式ではランチャーが作業ディレクトリを変えて実行することで `portable.dat` を見せていた。起動元への権限帰属を避けつつ、Finderから直接開いた場合も設定を隔離する必要があった。`app/app.pro` の `CONFIG+=keyboard_portable` で定義と署名対象の真偽値 `MLKeyboardPortable` を同時に付ける。`app/main.cpp` はユーザーの実ホームを `getpwuid` で決め、設定読み込み前に所有者・権限・実体パスと書き込み可否を確認する。失敗時は起動を中止する。

`scripts/keyboard-launcher/Start.m` は固定パス、署名元、識別子、専用モード、専用設定を検査し、`NSWorkspaceOpenConfiguration` で新規インスタンスを要求する。名前で別アプリを代用せず、起動後の実行ファイルのパスも照合する。ランチャーは入力を扱わない。開発環境で起動した既存arm64版と、同じソースから新たに作ったUniversal版の検証範囲は異なる。[NSWorkspace.OpenConfiguration](https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration)

### 15. 初回登録のNotFound

**症状**　初回に「ヘルパーを利用できません」と表示され、登録操作に進めなかった。`SMAppServiceStatusNotFound` を未同梱と同じ状態にまとめていた。**修正**　`keyboardhelper.mm` が同梱と署名を先に検証した上で `NotFound` を区別する。`app/gui/keyboardpicker.cpp` と `KeyboardDialog.qml` が未登録・登録情報なしの両方で本人による登録を許す。表示や再確認だけでは登録しない。実際に承認待ちから登録済みへ進んだ。他のNotFoundまで必ず初回登録と断定しない。

### 16. ヘルパー自身の入力監視

**症状**　登録後にテストが一瞬で終了した。LaunchDaemonが起動しても自分のHID権限で止まっていた。**対処**　「Finderでヘルパーを表示」で対象を特定し、システム設定の入力監視で「＋」から実行ファイルを指定した。ドラッグでは追加できなかったが、ファイル選択では追加できた。許可後に5秒タイムアウト、押下検出、それぞれの解放後の通常入力を確認した。管理者の登録承認、本体の入力監視、ヘルパーの入力監視は個別に判定する。

### 17. 通常版と同一のBundle ID

**リスク**　アプリファイルの改名だけではQtの設定・識別情報を分けられない。起動や権限設定で「Moonlight」とだけ表示される場合がある。`~/Applications/Moonlight-Keyboard.app` と通常版 `/Applications/Moonlight.app` を分け、パスと署名を照合する。XPC条件式にも識別子が含まれる。識別子変更は単なるアプリ名の変更では済まない。TCCの扱いは署名要件にも依存する。[TN3127のDesignated Requirement](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

### 18. QSettingsとportable.dat

**実装**　専用ビルドでは `~/Library/Application Support/Moonlight-Keyboard/` に移動し、`portable.dat` と `moonlight-stream.com/Moonlight.ini` を必須にする。`QSettings::IniFormat` のユーザー・システム両スコープをこの領域へ向ける。通常ビルドは従来の作業ディレクトリ判定を保つ。`scripts/init-keyboard-profile.sh` は初回のみ新規作成する。専用領域は700、ファイルは600。証明書・秘密鍵などを含むINIを丸ごと転載しない。TCCやプロセスロックまでINIの中にあるわけではない。

### 19. KeyboardDuplicateの保存先

**問題**　従来の `CFPreferences` への直接書き込みはQtのportable設定を経由しない。重複した機器を列挙するだけで通常版の設定領域へ印が残り得た。旧版での解除前に、同一シリアル機をいったん1台に減らした。

**修正と確認**　専用版では `mackeyboard.cpp` が重複を検出し、`keyboardbinding.cpp` の `Identity::syncDuplicateHistory` が専用INIの `KeyboardDuplicate` にハッシュ単位の印を追加する。一括置換せず `sync()` 前後の状態を使い、並行追加をマージする。読み書きに失敗した場合は個体IDでの選択を許さない。デーモンはユーザー設定に触れず独自に列挙する。通常ビルドの従来動作は維持し、列挙スモークテストは履歴を書かない。2子プロセスでの同時追記と実機での通常版設定不変を確認した。[QSettingsの複数プロセス利用条件](https://doc.qt.io/qt-6/qsettings.html#accessing-settings-from-multiple-threads-or-processes-simultaneously)

## 同型機と配信セッション

### 20. 複数インターフェースの集約

**実測**　検証に使った複合USB機器は、1台につき2つのキーボードインターフェースを持っていた。1行を1インターフェースにすると、同じ機器が二重に見え、一部だけがMacに残り得る。`usbDevice` がUSB親のレジストリIDを取り、`Inventory` が親ごとにまとめる。2台分が2行、専有時に4インターフェースになることを確認した。インターフェース間のシリアル由来情報が一致しなければ一時指定に限定する。

### 21. 同一シリアルを持つ2台

**実測**　2台ともシリアルが空でなく、同じ値だった。ベンダーID・製品ID・シリアル由来の `usb:` 識別子は衝突する。`mackeyboardidentity.h` は衝突したIDを曖昧とし、`attach:` にブートセッションUUIDとUSB親のレジストリIDを組み合わせる。ブート識別子が得られない場合はプロセス固有になるため、他プロセスやヘルパーの再照合で失敗し得る。

**判断**　USB位置と番号末尾は選択の目印に限る。5秒テストで実物を確かめ、Host AとHost Bに別々の一時IDを保存する。再接続後は同じポートでも番号が変わり、再指定で復帰した。USBシリアル、画面のID断片、実機番号は共有しない。

### 22. 2プロセスの競合と設定の破損

**実装**　`keyboardbinding.cpp` はホストUUIDをエンコードして `KeyboardBindings/v1` に1ホスト1レコードを保存する。`ComputerManager` が書き換えるホスト配列から分離している。`Lease` は `QStandardPaths::AppLocalDataLocation` の `keyboard-leases` 以下に現在の接続ID由来の `QLockFile` を置く。これは専用INIと別である。時間だけで生きているロックを破棄しない。UIの使用中表示は参考であり、実際には解決、ロック取得、専有直前の再列挙、ヘルパー内の予約とOSによる排他取得を組み合わせる。テスト中・配信中の同じ機器の取り合いを防ぐ。

**公開前レビューでの修正**　実機検証後にテストで、明示的な無効値とキー未設定が混同されること、文字列のフラグが真に変換されること、専用ビルドで空のホストUUIDが標準入力になることを再現した。キーの存在を区別し、個体IDの記憶・自動再開は真偽型の明示許可だけを採用した。専用ビルドは空UUIDを転送無効にする。正常な新規ホストの既定値は標準のまま。設定が丸ごと消えて新たに作られた場合と初回利用は区別できないため、配信前に両PCのモードを確認する。

### 23. フォーカス移動と修飾キー

**判断と実装**　標準入力はフォーカス喪失時にキーを解放する必要があるが、専有経路では物理的に離したイベントも引き続き受け取れる。`app/streaming/session.cpp` が各配信に `StreamKeyboard` を作り、`keyboardroute.h` が押下集合と左右の修飾キーを独立管理する。`input.cpp` は専用・転送なしでシステムキーのキャプチャを抑制する。専有入力は `keyboard.cpp` の既存キー変換処理に直接渡し、SDLのグローバルキューやMacへ再注入しない。専用機器からのローカルショートカットやクリップボード転送を起こさない。Mac操作用機器からのローカル操作は許可したものに限る。

**実測**　両方を背面にした同時入力、別々のShiftとCtrl、長押しの途中でフォーカスを変えて離した場合に、他方へ混入せず目的の転送だけが続き、解放で止まった。

### 24. 専有解除・通信断・取り外し

**実装**　`StreamKeyboard::stop` は接続状態を落とす際に通常キー、修飾キーの順に解放し、キャプチャ、プロセスロックの順に閉じる。セッション終了時は入力処理の破棄より先に停止する。USB取り外しや取得失敗で別機器へ移らない。既知の一意IDで自動再開を許可した場合だけ、未接続状態から再試行する。

**監視範囲**　本体は制御応答の途絶を約1.8秒で検出する。デーモンは更新が2秒途絶えた予約や開始から5秒のプローブを次の処理で失効させる。XPC中断・無効化時は同じRunLoop上で解放し、閉じた接続の遅延応答を無視する。画面ロック、スリープ、ユーザー交代の通知とセッション確認にも依存する。ネットワークが既に失われた場合にWindowsへキー解放が必ず届くことや、停止中のプロセスが期限ちょうどに解放することまでは保証できない。実機未確認の障害系はテスト記録を参照。

## ビルド、配布、保守

### 25. Universalビルドと署名の検証

**実装**　`QMAKE_APPLE_DEVICE_ARCHS="x86_64 arm64"` を初回のqmakeに指定し、ヘルパーとランチャーにも2つの `-arch` を与える。Qt配備とヘルパーの組み込み後にdylib・プラグイン・framework、ヘルパー、本体の順に署名する。ランチャーは別に作る。`--deep` による一括署名には依存しない。

**検査**　各コードの署名は `codesign --verify --strict --all-architectures` で調べる。開発署名後は各スライスで `codesign --display --verbose=4 --arch arm64 "$app"` 等を実行し、識別子・署名元・Team ID・runtimeをローカルで照合する。禁止権限には `keyboardxpc.h` と `scripts/build-keyboard-launcher.sh` の要件を用いる。`xcrun vtool -arch arm64 -show-build "$exe"` で最低OSを確認する。先行検証の本体内は107本・214スライスだったが、Qtの構成で数は変わる。ライブラリのロード先がビルド機の絶対パスに依存していないことも確認する。

### 26. lipoの複数アーキテクチャ指定

**再現**　Xcode 27.3環境で `lipo "$binary" -archs` が2種類を列挙した同じファイルでも、`lipo "$binary" -verify_arch arm64 x86_64` は `requires exactly one input file` で失敗した。原因となるツール内部の変更は未確認。`tests/keyboard-routing/run.sh`、ランチャー生成、CIでは各アーキテクチャを1回ずつ検査する。

```bash
for arch in arm64 x86_64; do
    lipo "$binary" -verify_arch "$arch" || exit 1
done
```

### 27. GitHub Actionsとローカルの差

**背景**　旧CIのビルドはヘルパー同梱済みでも専用モードがなかった。`.github/workflows/build.yml` が呼ぶ `build-win-mac.yml` で、対象forkの対象ブランチのpushと同じfork内の対象PRをIntelランナーに振り分ける。PRの `github.ref` はマージ用refなので、同じリポジトリからの `github.head_ref` も確認する。`keyboard-routing.yml` もpushとmaster向け対象PRで動かす。[GitHubのイベント仕様](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#pull_request)

**手順**　`macos-26-intel`、Qt 6.11.3、配布済みNode.js、`create-dmg` を使う。別SDKを必要とするMimer SQLドライバは専用ジョブの配備時だけ除外し、終了時に戻す。`KEYBOARD_PORTABLE=1` を渡し、`MLKeyboardPortable` の型と値、LaunchDaemonのラベル・プログラム・Machサービス、両アーキテクチャ、署名、非特権起動の拒否を確認する。新規ランナーの実ホームに専用設定を初期化してDMG上の本体に `--version` を実行する。CIには個人の秘密鍵を渡さず、実機のTCC許可や登録をしない。

**差異**　PRの `GITHUB_SHA` はマージ検証用コミットで、push版の先端と異なることがある。開発環境で再署名する際はpush版の実行・コミット・ZIPダイジェストをひと組で照合する。以前のSteam Linkジョブ は `PlatformCrypto.c` の証明書検証用定数が未定義で失敗した。macOSの成功とワークフロー全体の状態を別々に記録し、失敗を隠さない。

### 28. 開発署名、Gatekeeper、Developer ID、公証

**実測**　Apple Development署名済みの本体と新しいランチャーは静的検証に合格したが、開発環境の配布評価は両方とも `rejected`。制限環境内の `spctl` では内部エラーとなり、通常環境で再確認した。開発機での起動成功は配布先の結果を予測しない。拒否の個別の内部理由は断定しない。

**仕様と判断**　macOS 27.3 SDKの `ServiceManagement.framework/Headers/SMAppService.h` はLaunchDaemonを含むアプリに公証を求める。標準の外部配布を目指す場合はDeveloper ID Application、Hardened Runtime、セキュアタイムスタンプによる全コードの署名とApple公証が必要となる。Apple Developmentやアドホック署名は公証の対象にならない。配布先での実行と登録は未確認。[Appleの公証要件](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)・[Gatekeeper](https://support.apple.com/ja-jp/102445)

### 29. 配布用ZIPの作成と再検査

**手順**　CIのZIPは署名前の入力。以下は[署名手順](macos-keyboards.ja.md)の後、同じシェルで検証済みの `app`、`start` と同梱された2ファイルから検証用パッケージを作る例。公証を行う場合は先にチケットをアプリへ添付し、検証してから最終ZIPを作り直す。[公証手順のカスタマイズ](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

```bash
set -euo pipefail
umask 077
out="$(mktemp -d /private/tmp/moonlight-handoff.XXXXXXXX)"
kit="$out/Moonlight-Keyboard-macOS"
mkdir "$kit"
ditto "$app" "$kit/Moonlight-Keyboard.app"
ditto "$start" "$kit/Moonlight Keyboard Start.app"
cp init-keyboard-profile.sh "$kit/"
cp macos-keyboard-deployment.ja.md "$kit/README.ja.md"
cd "$out"
archive=Moonlight-Keyboard-macOS.zip
ditto -c -k --sequesterRsrc --keepParent "$kit" "$archive"
shasum -a 256 "$archive" > "$archive.sha256"
shasum -a 256 -c "$archive.sha256"
unzip -tq "$archive"
mkdir verify
ditto -x -k "$archive" verify
for bundle in verify/Moonlight-Keyboard-macOS/*.app; do
    codesign --verify --deep --strict --all-architectures "$bundle"
done
```

上記の作業先は一時領域なので、必要なZIPと検証ファイルだけを本人専用の保管先に移す。署名元と配布評価は展開後にも確認する。ハッシュの同梱だけでは配布元の信頼は保証されない。公開証明書も個人を識別し得るため開発署名済みZIPを公開しない。専用設定、ログ、バックアップを配布物に含めない。

### 30. 署名・アプリの更新と上流追従

期限前に開発機で有効な署名IDと中間証明書を確認する。検証済みの新規コピーに署名し、ヘルパーを含む全コードと新規ランチャーを照合する。署名の種類やTeam IDが変わればXPC、ランチャー、TCCの判定に影響し得る。更新前に配信を止め、旧版で登録を解除してから交換し、再登録と権限を確認する。SDK `SMAppService.h` も実行ファイルやplistの変更時に再登録を求めている。[更新・復旧・削除](macos-keyboard-deployment.ja.md)

上流を取り込む際は `Session::exec` のイベント順、SDLショートカット・フォーカス喪失時のキー解放、`app/main.cpp` の設定読み込み順、ホストUUIDの扱い、Qtの配備内容、最低OS、CIランナーを先に比較する。差分に応じて [テスト記録](macos-keyboard-testing.ja.md) の該当項目を再実施する。配布可否と入力の正しさは別々に記録する。

## SDKの根拠を手元で再確認する

```bash
sdk="$(xcrun --sdk macosx --show-sdk-path)"
fw="$sdk/System/Library/Frameworks"
grep -n 'SeizeDevice' "$fw/IOKit.framework/Headers/hid/IOHIDDevice.h"
grep -n 'CodeSigningRequirement' "$fw/Foundation.framework/Headers/NSXPCConnection.h"
grep -nE 'notarized|re-registered|unregister before' "$fw/ServiceManagement.framework/Headers/SMAppService.h"
```

ここで列挙したSDKの条件は確認時点のもの。OS・Xcode更新時には対象SDKと実機の両方で確認する。
