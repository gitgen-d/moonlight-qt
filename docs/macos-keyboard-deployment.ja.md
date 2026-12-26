# macOS専用ビルドの配布、導入、更新と復旧

## 導入前の確認

- 開発環境では同型2台の手動割り当て、実際の2配信とバックグラウンド入力が成功しました。[検証記録](macos-keyboard-testing.ja.md) で対象ソースと未確認事項を確認してください。
- 配布先のmacOSバージョン（`sw_vers -productVersion`）、CPUアーキテクチャ、管理ポリシー、必要な管理者承認を確認します。入力監視やバックグラウンド実行に制限がある場合は管理者に確認します。管理プロファイルは変更しません。
- 開発署名を施した検証用ZIPと、CIで生成するアドホック署名のDMGを区別します。DMGから配布物を作るには[ビルドと署名](macos-keyboards.ja.md)を参照してください。開発署名済みのアプリや利用者の設定は公開しません。
- 進める順は、配布経路の決定、整合性と配布評価、配置、専用設定、単体起動、新規ペアリング、権限と登録、1台テスト、2配信です。作業中の問題は [開発記録](macos-keyboard-development.ja.md) で該当箇所を確認します。

## まず配布可否を確認する

macOS 13以降でのログイン後の利用を対象にしています。配布先での起動、ヘルパー登録、入力監視、実配信はそれぞれ未検証です。

**検証用の開発署名済みZIPは未公証です。** 検証に使った本体と、同じApple Development証明書で署名したUniversalランチャーを組み合わせました。計108本がarm64とx86_64に対応し、arm64コードの最低OSはすべて13.0以下でした。署名の整合性は確認しましたが、開発環境での `spctl --assess --type execute` は本体・ランチャーともに `rejected` でした。このZIPを配布評価に合格したものとして扱わないでください。

AppleのmacOS 27.3 SDKの `ServiceManagement.framework/Headers/SMAppService.h` は、LaunchDaemonを含むアプリに公証を求めています。開発環境では登録できましたが、別環境への配布ではこの要件を満たす方法を推奨します。起動できても登録拒否や権限不足があれば、そこで止めます。Gatekeeperの無効化、隔離属性の削除、信頼設定の変更、TCCのリセットは行いません。[Macでアプリを安全に開く](https://support.apple.com/ja-jp/102445)

### 署名と更新の判断

| 署名方法 | 配布先の条件と検証状況 |
| --- | --- |
| 開発環境でのApple Development署名を保持 | 再署名せず静的検査できます。検証用ZIPは開発環境で配布評価を通過しておらず、別環境での起動・登録は未確認です。 |
| 配布先で開発署名する | 未検証の開発手順です。管理ポリシーが許す場合に、専用の開発署名IDを配布先のXcode等で用意します。別環境の秘密鍵は移しません。検証済みの入力から全コードを同じ署名元で署名し、ランチャーも同じTeam IDで再構築します。開発署名で公証要件は満たせません。 |
| Developer ID署名と公証 | 配布先での開発環境の準備は不要です。配布元で証明書取得と公証を行います。配布先での管理者承認と動作確認は別途必要です。 |

- **開発検証**　無料のPersonal Teamで作成したApple Development証明書を使用しています。証明書ごとの有効期限は開発環境のキーチェーンアクセスで確認します。セキュアタイムスタンプと埋め込みプロビジョニングプロファイルはありません。無料アカウントの7日という制限は、対象のプロファイルなどに関するものです。今回の構成が7日で動かなくなるとは判断できません。証明書の期限まで動作が保証されるわけでもありません。[Appleのアカウント条件](https://developer.apple.com/help/account/basics/about-your-developer-account)・[TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)
- **開発署名の更新**　期限前に開発環境のXcodeのアカウント設定で証明書を確認し、必要に応じて新しいApple Development証明書を用意します。期限内の有効な署名IDで、検証済みビルドの新しいコピーに同梱コードから順に再署名します。本体・ヘルパーのTeam IDと相互認証要件を再検査し、ランチャーも作り直します。署名の変更後はMacごとに入力監視と登録状態を再確認します。[TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)
- **別環境への配布**　Apple Developer Program加入後に開発環境でDeveloper ID Applicationを用意します。本体・ヘルパー・ライブラリ・ランチャーすべてにHardened Runtimeとセキュアタイムスタンプを付けて署名します。両アプリを含めてAppleへ公証を申請し、承認後に各アプリにチケットを添付・検証してから再圧縮し、配布物のSHA-256を取り直します。開発署名用スクリプトだけでは公証は完了しません。Apple Development署名では公証を申請できません。検証用ZIPの公証は未実施です。[Developer ID証明書](https://developer.apple.com/help/account/certificates/create-developer-id-certificates)・[Appleの公証要件](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

開発環境でDeveloper ID署名と公証を済ませる配布手順なら配布先にXcode、Qt、Homebrew、開発者の秘密鍵、再署名作業は不要です。配布先で必要なのはOSによる実行許可、管理者によるヘルパーの承認、利用者による入力監視の許可、Apolloとの新規ペアリングです。

## 初回導入

1. 配布元から受け取るのは対象ZIPと検証用の `.sha256` だけです。設定フォルダ、キーチェーン、既存のペアリング情報、バックアップは転送しません。コード署名には署名者の公開証明書が含まれるので開発用ZIPは公開しません。ZIPのあるフォルダで次を実行し、開発環境で控えたハッシュとも別経路で照合します。署名者は開発環境の検証記録とローカルで照合してください。失敗すれば展開しません。

   ```sh
   shasum -a 256 -c Moonlight-Keyboard-macOS.zip.sha256
   ```

2. Finderで展開し、ターミナルで展開先の `Moonlight-Keyboard-macOS` フォルダに移動します。下記は読み取り検査です。専用モードは `true`、署名検査は成功、配布評価は両方 `accepted` が目安です。**今回の開発用ZIPには配布評価での拒否が確認されています。拒否・エラーがあれば、以降の導入を保留して開発環境で署名と公証を見直します。**

   ```sh
   (
       set -e
       test "$(plutil -extract MLKeyboardPortable raw -expect bool -o - "Moonlight-Keyboard.app/Contents/Info.plist")" = true
       for app in "Moonlight-Keyboard.app" "Moonlight Keyboard Start.app"; do
           codesign --verify --deep --strict --all-architectures "$app"
           spctl --assess --type execute --verbose=2 "$app"
       done
   )
   ```

3. 検査を通った2つのアプリだけをFinderでホーム直下の `Applications` に入れます。フォルダがなければ本人のホームに作成します。既存の同名ファイルには上書きしません。固定パスは次の通りです。

   - `~/Applications/Moonlight-Keyboard.app`
   - `~/Applications/Moonlight Keyboard Start.app`

4. 初回だけ、確認済みの展開先で一般ユーザーとして `/bin/bash ./init-keyboard-profile.sh` を実行します。既存の専用設定がある場合は実行不要です。新規作成されるのは本人専用の `~/Library/Application Support/Moonlight-Keyboard/` 以下の `portable.dat` と `moonlight-stream.com/Moonlight.ini` です。ディレクトリは700、ファイルは600です。配信はウィンドウ表示、絶対マウス、切断時のリモートアプリ終了なし、PC自動検出オフで始めます。PCは手動で追加します。
5. Finderで **Moonlight Keyboard Start** を1回開きます。日常の起動にはこのランチャーを使います。起動ごとに新しいプロセスが開き、同じ専用設定を共有します。ターミナルは閉じて構いません。本体は通常版とBundle IDが共通なので、アプリ名だけで起動先を決めないでください。`/Applications/Moonlight.app` と通常版の設定はそのまま残します。

## ヘルパーの登録とキーボードの割り当て

1. 改修版1プロセスだけの状態でHost A・Host BのPCをそれぞれ追加して新規にペアリングします。Apolloの各PCで **PIN → Device Management** から新規クライアントに **Launch Apps / Keyboard Input / Mouse Input** があることを確認します。既存のクライアントは変更しません。[Apolloの権限一覧](https://github.com/ClassicOldSong/Apollo/wiki/Permission-System)　以後もPCの追加・削除・ペアリング変更は1プロセスで行います。
2. PCを右クリックし、**キーボード設定… → 専用キーボード → 入力監視の許可を確認**。システム設定の **プライバシーとセキュリティ → 入力監視** で本体だけを許可します。表示が「Moonlight」でも、追加時に `~/Applications/Moonlight-Keyboard.app` を選んだことを確認します。Terminal、Codex、ランチャー、通常版には付与しません。必要なら改修版を終了して専用ランチャーで開き直します。
3. 同じダイアログを下へスクロールし、本人が **ヘルパーを有効化…** を押します。Mac全体に登録されます。**システム設定を開く** から「ログイン項目と機能拡張」などのバックグラウンド項目で対象だけを管理者が承認し、アプリの **状態を再確認** で「登録済み」を確認します。[Appleの登録仕様](https://developer.apple.com/documentation/servicemanagement/smappservice/register%28%29)
4. 外付けキーボードを2台とも接続します。各PCに別々の接続番号を選び、**入力を確認（5秒）** の専有中に対象の実機だけで1回押します。ヘルパーの入力監視が必要と出た場合は **Finderでヘルパーを表示** で確認し、入力監視の「＋」から ⇧⌘G で次のファイルを指定します。ファイル自体は起動しません。

   ```text
   ~/Applications/Moonlight-Keyboard.app/Contents/Library/LaunchServices/io.github.gitgen-d.moonlight.keyboard
   ```

5. 該当する場合はヘルパーだけをオンにして再確認します。2台が同一シリアルの場合は、**USBの個体IDで記憶する** と **自動で再開** はオフにします。呼び名をHost A、Host Bとして各PCで保存します。別環境のUSB位置や番号は引き継ぎません。内蔵キーボードはMac操作用に残します。
6. 1つ目でHost AのDesktopを開き、ランチャーをもう一度開いてHost BのDesktopを開始します。両PCで空のメモ帳、Macで空のテキストエディットを用意し、Macが手前でもそれぞれの入力先だけに届くことを確認します。通常入力の確認には内蔵キーボードを使います。登録表示や5秒テストだけでは配信中のヘルパー経路は確定できません。必要な場合はヘルパーの起動と対象インターフェースの占有元を確認します。キー内容の記録は不要です。

専有中は、Macの別アプリを前面にしても指定したキーボードの入力がWindowsに届きます。手前にした配信に対して、**内蔵キーボード** の Control＋Option＋Shift＋K で一時停止・再取得、Control＋Option＋Shift＋Q で切断できます。停止後や専有失敗時には専有していたキーボードの入力がMacへ戻る可能性があります。USBの抜き差し、再起動、スリープ復帰後に番号が変わったら、該当配信を終了し、5秒テストで再選択してから接続します。

2配信の検証では両方を背面にし、同時入力と修飾キー、フォーカス移動、専有停止と復帰を確認します。最後に両配信を切断して両方の通常入力復帰を確認し、[検証記録](macos-keyboard-testing.ja.md) に開発環境と区別して追記します。

## 更新、復旧、削除

- **更新**　新しい配布物を先に別の場所で検証します。配信と入力テストをすべて止め、登録した旧版で **登録を解除… → このMacで登録を解除** を実行し、状態を確認して改修版をすべて終了します。旧アプリ2本を一組で保管し、新しい2本を同じ固定パスに配置します。専用設定の初期化は繰り返しません。ランチャーから起動し、再登録・管理者承認・入力監視・5秒テストを確認します。
- **復旧**　新版で登録済みなら同じ手順で解除して終了後、検証済みの旧アプリ2本を元のパスに戻します。専用設定は保持し、旧版で再登録します。重複履歴の分離に未対応の旧版を使う場合には、設定画面を開く前に対象機器を1台だけにします。登録解除を確認できない場合はコピーを削除せず、登録元とシステム設定の状態を確認します。
- **削除**　更新時と同じ順に登録解除と終了を行い、改修版と確認できる入力監視の許可だけを解除し、専用の2本を取り除きます。通常版や同名の不明な項目には触れません。専用設定にはペアリング用の秘密情報が含まれます。再利用するなら本人のMac上で保護し、完全に廃止する場合だけ配布先の専用設定と各Apolloの対象クライアントを個別に取り除きます。
