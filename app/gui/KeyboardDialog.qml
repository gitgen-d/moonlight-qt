import QtQuick 2.9
import QtQuick.Controls 2.5
import QtQuick.Layouts 1.3

import StreamingPreferences 1.0

NavigableDialog {
    id: dialog

    property var picker
    property var navigation
    property string pcUuid
    property string pcName
    property string wantedId
    property var choices: []
    readonly property bool ja: StreamingPreferences.language === StreamingPreferences.LANG_JA ||
                               (StreamingPreferences.language === StreamingPreferences.LANG_AUTO &&
                                Qt.locale().name.indexOf("ja") === 0)
    readonly property string menuLabel: ja ? "キーボード設定…" : qsTr("Keyboard settings…")
    readonly property bool dedicated: mode.currentIndex === 2
    readonly property var selected: device.currentIndex >= 0 && device.currentIndex < choices.length &&
                                    (choices[device.currentIndex].deviceId === wantedId ||
                                     (wantedId && choices[device.currentIndex].stableId === wantedId)) ?
                                        choices[device.currentIndex] : null
    readonly property bool testing: !!picker && (picker.status === "testing" || picker.status === "connecting")
    readonly property string helperState: dedicated && picker ? picker.helperStatus : ""
    readonly property bool canRegisterHelper: helperState === "notRegistered" || helperState === "notFound"
    readonly property bool helperRegistered: helperState === "enabled" || helperState === "approval"
    property bool confirmRemoval: false

    onHelperStateChanged: confirmRemoval = false
    onTestingChanged: confirmRemoval = false

    width: Math.min(540, window.width - 24)
    height: Math.min(implicitHeight, Math.max(100, window.height - 24))
    title: ja ? "キーボード設定" : qsTr("Keyboard settings")
    closePolicy: Popup.CloseOnEscape

    function configure(uuid, name) {
        picker.cancelTest()
        pcUuid = uuid
        pcName = name
        var saved = picker.binding(uuid)
        mode.currentIndex = saved.mode
        wantedId = saved.deviceId
        nickname.text = saved.name
        remember.checked = wantedId.indexOf("usb:") === 0
        reconnect.checked = saved.reconnect && remember.checked
        refresh()
        area.contentY = 0
        open()
    }

    function refresh() {
        picker.cancelTest()
        confirmRemoval = false
        if (dedicated)
            picker.refreshHelper()
        choices = dedicated ? picker.devices() : []
        // Never substitute the first device for a missing or ambiguous selection.
        device.currentIndex = -1
        for (var i = 0; i < choices.length; ++i) {
            if (wantedId && (choices[i].deviceId === wantedId || choices[i].stableId === wantedId)) {
                if (!choices[i].persistent)
                    remember.checked = false
                device.currentIndex = i
                break
            }
        }
    }

    function helperFeedback(state) {
        switch (state) {
        case "unsupported": return ja ? "このmacOSではヘルパーを利用できません。" :
                                        qsTr("The helper is unavailable on this version of macOS.")
        case "untrusted": return ja ? "この署名ではヘルパーを使えません。アドホック署名のテスト版は非対応です。" :
                                      qsTr("This signature does not support the helper. Ad-hoc signed builds cannot use it.")
        case "notRegistered": return ja ? "未登録です。配信中や入力確認中に選択したUSBキーボードを専有するために使います。" :
                                          qsTr("Not registered. The helper reserves your selected USB keyboard during a stream or input test.")
        case "notFound": return ja ? "macOSで登録情報を確認できません。初回は「ヘルパーを有効化…」で登録を試せます。" :
                                     qsTr("macOS could not find the service. For first-time setup, try Enable helper…")
        case "approval": return ja ? "管理者の承認待ちです。システム設定で承認後、状態を再確認してください。" :
                                     qsTr("Awaiting administrator approval. After approval in System Settings, check the status again.")
        case "enabled": return ja ? "登録済みです。入力を確認して専有できるか試してください。" :
                                    qsTr("Registered. Test input to check whether the keyboard can be reserved.")
        case "unavailable": return ja ? "ヘルパーを利用できません。アプリのインストール状態を確認してください。" :
                                        qsTr("Helper unavailable. Check your Moonlight installation.")
        default: return ja ? "ヘルパーの状態を再確認してください。" : qsTr("Check the helper status again.")
        }
    }

    function feedback(status) {
        switch (status) {
        case "connecting": return ja ? "専有を確認中です。案内が出るまでキーを押さずにお待ちください。" :
                                       qsTr("Waiting for exclusive access. Wait for the prompt before pressing a key.")
        case "testing": return ja ? "専有中です。選んだキーボードのキーを1つ押してください。" :
                                     qsTr("Keyboard reserved. Press a key on the selected keyboard.")
        case "verified": return ja ? "選んだキーボードの入力を確認しました。" :
                                      qsTr("Key press detected on the selected keyboard.")
        case "timeout": return ja ? "入力を確認できませんでした。選択を確認してください。" :
                                     qsTr("No key press detected. Check the selected device.")
        case "permission": return ja ? "システム設定の「プライバシーとセキュリティ」→「入力監視」でMoonlightを許可し、必要に応じて再起動してください。" :
                                        qsTr("Allow Moonlight in System Settings → Privacy & Security → Input Monitoring. Restart Moonlight if requested.")
        case "privilege": return ja ? "キーボードの専有には入力監視の許可に加え、管理者が承認したヘルパーが必要です。" :
                                      qsTr("Reserving a keyboard requires both Input Monitoring and an administrator-approved helper.")
        case "helperPermission": return ja ? "ヘルパーが入力を取得できません。システム設定の「入力監視」でヘルパーの許可も確認してください。" :
                                             qsTr("The helper cannot read input. Check its Input Monitoring permission in System Settings.")
        case "helperDisconnected": return ja ? "ヘルパーとの接続が切れました。状態を確認してからもう一度お試しください。" :
                                               qsTr("Lost connection to the helper. Check its status and try again.")
        case "helperDenied": return ja ? "ヘルパーへのアクセスが拒否されました。署名と承認の状態を確認してください。" :
                                         qsTr("Helper access denied. Check the app signature and administrator approval.")
        case "helperError": return ja ? "ヘルパーの操作に失敗しました。状態を再確認してください。" :
                                        qsTr("The helper operation failed. Check its status again.")
        case "granted": return ja ? "入力監視が許可されています。" : qsTr("Input Monitoring is allowed.")
        case "error": return ja ? "キーボードを確保できませんでした。接続と権限を確認してください。" :
                                   qsTr("Could not reserve the keyboard. Check the connection and permission.")
        case "saveError": return ja ? "設定を保存できませんでした。" : qsTr("Unable to save the settings.")
        case "busy": return ja ? "別のウィンドウで使用中です。解放してから一覧を更新してください。" :
                                  qsTr("Already in use. Release the keyboard, then refresh the list.")
        case "missing": return ja ? "キーボードを特定できません。一覧を更新し、もう一度選んでください。" :
                                     qsTr("Keyboard unavailable or ambiguous. Refresh and select it again.")
        }
        if (!dedicated)
            return ""
        if (!selected && wantedId)
            return feedback("missing")
        if (!choices.length)
            return ja ? "外付けUSBキーボードを接続し、一覧を更新してください。" :
                        qsTr("Connect an external USB keyboard and refresh the list.")
        if (selected && selected.busy)
            return feedback("busy")
        if (selected && !selected.persistent)
            return ja ? "一時的な識別情報です。抜き差し後は再選択してください。" :
                        qsTr("Temporary identity. Select this keyboard again after unplugging it.")
        return ""
    }

    onOpened: {
        if (navigation) navigation.setUiNavMode(true)
        mode.forceActiveFocus(Qt.TabFocus)
    }
    onAboutToHide: {
        confirmRemoval = false
        if (picker) picker.cancelTest()
        if (navigation) navigation.setUiNavMode(false)
    }

    contentItem: Flickable {
        id: area
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: form.implicitHeight
        implicitHeight: Math.min(contentHeight, Math.max(100, window.height - 180))
        ScrollBar.vertical: ScrollBar {}

        ColumnLayout {
            id: form
            width: area.width - 10
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: dialog.ja ? "接続先　" + dialog.pcName : qsTr("Host  %1").arg(dialog.pcName)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.bold: true
            }

            ComboBox {
                id: mode
                objectName: "keyboardMode"
                Layout.fillWidth: true
                enabled: !dialog.testing
                // Replacing a ComboBox model during a language change silently
                // resets currentIndex and can turn a saved dedicated binding off.
                readonly property var labels: dialog.ja ? ["標準", "キーボード転送なし", "専用キーボード"] :
                                                          [qsTr("Standard"), qsTr("Keyboard input off"), qsTr("Dedicated keyboard")]
                model: 3
                displayText: labels[currentIndex] || ""
                delegate: ItemDelegate {
                    width: mode.width
                    text: mode.labels[index]
                    highlighted: mode.highlightedIndex === index
                }
                popup.onAboutToShow: if (dialog.navigation) dialog.navigation.setUiNavMode(false)
                popup.onAboutToHide: if (dialog.navigation) dialog.navigation.setUiNavMode(dialog.visible)
                onActivated: dialog.refresh()
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: mode.currentIndex === 0 ?
                          (dialog.ja ? "次回の接続から、通常のMoonlightの入力設定を使います。" :
                                       qsTr("Use normal Moonlight input settings on the next connection.")) :
                      mode.currentIndex === 1 ?
                          (dialog.ja ? "次回の接続から、このPCにキーボード入力を送りません。" :
                                       qsTr("Stop forwarding keyboard input to this PC on the next connection.")) :
                          (dialog.ja ? "専有中は別のアプリを使っていても、選んだキーボードの入力をこのPCだけに転送します。専有できないときは転送が止まり、Mac側に入力される場合があります。" :
                                       qsTr("While reserved, this keyboard controls only this PC, even in the background. If the reservation fails, forwarding stops and keystrokes may reach apps on the Mac."))
            }

            RowLayout {
                visible: dialog.dedicated
                Layout.fillWidth: true

                ComboBox {
                    id: device
                    objectName: "keyboardDevice"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    enabled: !dialog.testing && count > 0
                    model: dialog.choices
                    textRole: "label"
                    displayText: dialog.selected ? dialog.selected.label :
                                 (dialog.ja ? "USBキーボードを選択" : qsTr("Select a USB keyboard"))
                    popup.onAboutToShow: if (dialog.navigation) dialog.navigation.setUiNavMode(false)
                    popup.onAboutToHide: if (dialog.navigation) dialog.navigation.setUiNavMode(dialog.visible)
                    onActivated: {
                        var entry = dialog.choices[currentIndex]
                        if (entry && entry.deviceId !== dialog.wantedId &&
                            (!entry.stableId || entry.stableId !== dialog.wantedId)) {
                            dialog.picker.cancelTest()
                            dialog.wantedId = entry.deviceId
                            nickname.clear()
                            remember.checked = false
                            reconnect.checked = false
                        }
                    }
                }

                Button {
                    text: dialog.ja ? "更新" : qsTr("Refresh")
                    enabled: !dialog.testing
                    onClicked: dialog.refresh()
                }
            }

            TextField {
                id: nickname
                objectName: "keyboardNickname"
                Layout.fillWidth: true
                visible: dialog.dedicated
                enabled: !!dialog.selected && !dialog.testing
                maximumLength: 40
                placeholderText: dialog.ja ? "このPCでの呼び名（任意）" : qsTr("Nickname for this PC (optional)")
            }

            CheckBox {
                id: remember
                objectName: "keyboardRemember"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: dialog.dedicated
                enabled: !!dialog.selected && dialog.selected.persistent && !dialog.testing
                text: dialog.ja ? "USBの個体IDで記憶する" : qsTr("Remember this keyboard by its USB ID")
                onCheckedChanged: if (!checked) reconnect.checked = false
            }

            Label {
                Layout.fillWidth: true
                visible: dialog.dedicated && !!dialog.selected && dialog.selected.persistent
                wrapMode: Text.Wrap
                text: dialog.ja ?
                      "同型を使う場合は全台を接続し、IDが異なることを確認してから記憶してください。オフの場合は抜き差し後に再選択が必要です。" :
                      qsTr("Connect identical keyboards together and verify distinct IDs before remembering one. Otherwise select again after unplugging.")
            }

            CheckBox {
                id: reconnect
                objectName: "keyboardReconnect"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: dialog.dedicated
                enabled: remember.enabled && remember.checked
                text: dialog.ja ? "同じキーボードの再接続時に自動で再開" : qsTr("Resume when the same keyboard reconnects")
            }

            GridLayout {
                visible: dialog.dedicated
                Layout.fillWidth: true
                columns: form.width < 400 ? 1 : 2
                Button {
                    objectName: "keyboardTest"
                    Layout.fillWidth: true
                    // The list is a snapshot. The actual lease is checked on every attempt.
                    enabled: !!dialog.selected
                    text: dialog.testing ? (dialog.ja ? "確認を中止" : qsTr("Stop test")) :
                                           (dialog.ja ? "入力を確認（5秒）" : qsTr("Test input (5s)"))
                    ToolTip.visible: hovered && !dialog.testing
                    ToolTip.text: dialog.ja ? "選んだキーボードだけを最長5秒間専有します。入力は送信しません。" :
                                              qsTr("Reserve only the selected keyboard for up to 5 seconds. No input is sent.")
                    onClicked: {
                        if (dialog.testing)
                            dialog.picker.cancelTest()
                        else
                            dialog.picker.test(dialog.selected.deviceId)
                    }
                }
                Button {
                    objectName: "keyboardInputMonitoring"
                    Layout.fillWidth: true
                    enabled: !dialog.testing
                    text: dialog.ja ? "入力監視の許可を確認" : qsTr("Check Input Monitoring")
                    onClicked: dialog.picker.requestAccess()
                }
            }

            Label {
                Layout.fillWidth: true
                visible: text.length > 0
                wrapMode: Text.Wrap
                objectName: "keyboardFeedback"
                text: dialog.feedback(dialog.picker ? dialog.picker.status : "")
                font.bold: true
            }

            Button {
                objectName: "keyboardRevealHelper"
                Layout.fillWidth: true
                visible: dialog.dedicated && !!dialog.picker && dialog.picker.status === "helperPermission"
                text: dialog.ja ? "Finderでヘルパーを表示" : qsTr("Reveal helper in Finder")
                onClicked: dialog.picker.revealHelper()
            }

            ColumnLayout {
                objectName: "keyboardHelper"
                Layout.minimumWidth: 0
                Layout.maximumWidth: form.width
                Layout.fillWidth: true
                visible: dialog.dedicated
                spacing: 6

                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    font.bold: true
                    text: dialog.ja ? "USBキーボード専有ヘルパー" : qsTr("USB keyboard helper")
                }
                Label {
                    objectName: "keyboardHelperStatus"
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: dialog.helperFeedback(dialog.helperState)
                }
                Label {
                    visible: dialog.helperRegistered || dialog.canRegisterHelper
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: dialog.ja ?
                          "入力監視の許可とは別に管理者の承認が必要です。登録・解除は「保存」を待たず、このMac全体に適用されます。" :
                          qsTr("The helper needs administrator approval in addition to Input Monitoring. Registration changes apply to this Mac even if you cancel this dialog.")
                }
                GridLayout {
                    objectName: "keyboardHelperActions"
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: form.width
                    Layout.fillWidth: true
                    columns: form.width < 400 ? 1 : 2
                    enabled: !dialog.testing
                    visible: dialog.helperState !== "untrusted" && dialog.helperState !== "unsupported"

                    Button {
                        objectName: "keyboardEnableHelper"
                        visible: dialog.canRegisterHelper
                        Layout.fillWidth: true
                        text: dialog.ja ? "ヘルパーを有効化…" : qsTr("Enable helper…")
                        onClicked: dialog.picker.enableHelper()
                    }
                    Button {
                        objectName: "keyboardHelperSettings"
                        visible: dialog.helperRegistered
                        Layout.fillWidth: true
                        text: dialog.ja ? "システム設定を開く" : qsTr("Open System Settings")
                        onClicked: {
                            dialog.confirmRemoval = false
                            dialog.picker.openHelperSettings()
                        }
                    }
                    Button {
                        objectName: "keyboardRefreshHelper"
                        Layout.fillWidth: true
                        text: dialog.ja ? "状態を再確認" : qsTr("Check status")
                        onClicked: {
                            dialog.confirmRemoval = false
                            dialog.picker.refreshHelper()
                        }
                    }
                    Button {
                        objectName: "keyboardRemoveHelper"
                        visible: dialog.helperRegistered
                        Layout.fillWidth: true
                        text: dialog.confirmRemoval ?
                              (dialog.ja ? "解除を中止" : qsTr("Keep helper")) :
                              (dialog.ja ? "登録を解除…" : qsTr("Unregister…"))
                        onClicked: dialog.confirmRemoval = !dialog.confirmRemoval
                    }
                }
                Label {
                    visible: dialog.confirmRemoval
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: dialog.ja ?
                          "ほかの配信も専用キーボードを使えなくなり、入力がMacに戻る場合があります。すべての配信を終了してから解除してください。" :
                          qsTr("All streams on this Mac may lose their dedicated keyboards. Keystrokes may reach local apps. End all streams before unregistering.")
                }
                Button {
                    objectName: "keyboardConfirmRemoval"
                    visible: dialog.confirmRemoval && dialog.helperRegistered
                    enabled: !dialog.testing
                    Layout.fillWidth: true
                    text: dialog.ja ? "このMacで登録を解除" : qsTr("Unregister on this Mac")
                    onClicked: {
                        if (dialog.confirmRemoval && dialog.helperRegistered && !dialog.testing) {
                            dialog.confirmRemoval = false
                            dialog.picker.disableHelper()
                        }
                    }
                }
            }

            Label {
                Layout.fillWidth: true
                visible: dialog.dedicated
                wrapMode: Text.Wrap
                text: dialog.ja ?
                      "配信画面を手前にしてMacの別のキーボードで操作します。Ctrl+Option+Shift+K で一時停止・再開、Ctrl+Option+Shift+Q で切断できます。" :
                      qsTr("Focus the stream and use a different keyboard on the Mac. Ctrl+Option+Shift+K pauses or resumes the dedicated keyboard. Ctrl+Option+Shift+Q disconnects.")
            }
        }
    }

    footer: DialogButtonBox {
        Button {
            text: dialog.ja ? "キャンセル" : qsTr("Cancel")
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
        Button {
            objectName: "keyboardSave"
            text: dialog.ja ? "保存" : qsTr("Save")
            enabled: !dialog.testing && (!dialog.dedicated || !!dialog.selected)
            DialogButtonBox.buttonRole: DialogButtonBox.ActionRole
            onClicked: {
                if (dialog.picker.save(dialog.pcUuid, mode.currentIndex,
                                       dialog.selected ? dialog.selected.deviceId : "",
                                       nickname.text, reconnect.checked, remember.checked))
                    dialog.accept()
            }
        }
    }
}
