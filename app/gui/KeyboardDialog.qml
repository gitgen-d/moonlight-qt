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
    readonly property bool testing: !!picker && picker.status === "testing"

    width: Math.min(540, window.width - 24)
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

    function feedback(status) {
        switch (status) {
        case "testing": return ja ? "5秒以内に選んだキーボードのキーを1つ押してください。" :
                                     qsTr("Within 5 seconds, press a key on the selected keyboard.")
        case "verified": return ja ? "選んだキーボードの入力を確認しました。" :
                                      qsTr("Key press detected on the selected keyboard.")
        case "timeout": return ja ? "入力を確認できませんでした。選択を確認してください。" :
                                     qsTr("No key press detected. Check the selected device.")
        case "permission": return ja ? "システム設定の「プライバシーとセキュリティ」→「入力監視」でMoonlightを許可し、必要に応じて再起動してください。" :
                                        qsTr("Allow Moonlight in System Settings → Privacy & Security → Input Monitoring. Restart Moonlight if requested.")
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
                model: dialog.ja ? ["標準", "キーボード転送なし", "専用キーボード"] :
                                   [qsTr("Standard"), qsTr("Keyboard input off"), qsTr("Dedicated keyboard")]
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
                          (dialog.ja ? "次回の接続中は選んだキーボードを専有し、別のアプリを使用中もこのPCだけに転送します。未接続時は転送しません。" :
                                       qsTr("On the next connection, reserve this keyboard for this PC even in the background. No other keyboard will take over if it is unavailable."))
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
                visible: dialog.dedicated
                enabled: remember.enabled && remember.checked
                text: dialog.ja ? "同じキーボードの再接続時に自動で再開" : qsTr("Resume when the same keyboard reconnects")
            }

            RowLayout {
                visible: dialog.dedicated
                Layout.fillWidth: true
                Button {
                    objectName: "keyboardTest"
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
