# macOS キーボード改修の案内

`gitgen-d/moonlight-qt` の `codex/macos-keyboard-routing` で開発中。比較先は同じforkの `master`。外付けUSBキーボード2台を、別々のプロセスからそれぞれ指定したWindows PCへ転送する。専用構成はmacOS 13以降、arm64とx86_64のUniversalビルド。

## 作業別の入口

- **別のMacから開始**　[導入・更新・復旧](docs/macos-keyboard-deployment.ja.md)。最初にOS、管理ポリシー、配布物の署名・公証を確認する。
- **操作・ビルド・署名**　[利用手順](docs/macos-keyboards.ja.md)。CIのDMGはアドホック署名。動作中のアプリを上書きせず、検証したコピーで作業する。
- **設計変更・障害調査**　[開発記録](docs/macos-keyboard-development.ja.md)。HID、XPC、TCC、証明書、設定、CIの判断根拠を参照する。
- **検証範囲・回帰テスト**　[テスト記録](docs/macos-keyboard-testing.ja.md)。実機で使ったソース、後続修正、別環境での未検証項目を区別する。

## 守る動作とファイル

- `app/gui/KeyboardDialog.qml` と `keyboardpicker.cpp` でホスト別に選択する。同一シリアルは一時指定し、再接続後は手動で確認する。内蔵キーボードはMac操作用。
- `app/streaming/input/` の `mackeyboard.cpp` がUSB実体を集約し、`keyboardbinding.cpp` が割り当てとプロセス間ロックを扱う。`streamkeyboard.cpp` と `keyboardroute.h` は非アクティブでも専有入力だけを転送する。失敗時は別機器や標準入力へ切り替えない。
- `keyboardhelper.mm`、`keyboarddaemon.mm`、`keyboardxpc.h` が登録、専有、相互認証を担当する。本体は一般ユーザー。管理者承認と入力監視は対象を確認して本人が行う。署名条件を維持し、キー内容・設定本体・秘密情報・開発署名済みバイナリを共有しない。
- 通常版とBundle IDが共通。`app/main.cpp` の専用設定と `scripts/keyboard-launcher/Start.m` の固定パスを使う。上流を取り込む際はSDLのフォーカス・終了処理、Qt設定の初期化順、アプリ内の署名対象も比較する。

## 最短の確認

- ルートで `sh tests/keyboard-routing/run.sh`。Qtのプロセス間テストとQMLテストはテスト記録および `.github/workflows/keyboard-routing.yml` に従う。
- macOSで依存物を用意し、空の外部ビルド先から `qmake "$src/moonlight-qt.pro" CONFIG+=keyboard_portable QMAKE_APPLE_DEVICE_ARCHS="x86_64 arm64"`、`make -j6 release`。配布用の同梱・署名は利用手順に従う。CI構成は `.github/workflows/build-win-mac.yml` と `scripts/generate-dmg.sh` を参照する。
