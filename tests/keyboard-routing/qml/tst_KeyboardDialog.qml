import QtQuick 2.9
import QtQuick.Controls 2.5
import QtTest 1.2
import StreamingPreferences 1.0
import "../../../app/gui" as Client

Item {
    // Match the context provided by main.qml and NavigableDialog.
    id: window
    width: 800
    height: 700
    FocusScope { id: stackView; anchors.fill: parent }

    QtObject {
        id: pickerStub
        property var saved
        property var available
        property var written
        property string lookup
        property string tested
        property string status
        property string failure
        property int enumerations

        function binding(uuid) {
            lookup = uuid
            return saved
        }

        function devices() {
            enumerations++
            return available
        }

        function cancelTest() { status = "" }
        function test(id) { tested = id; status = "testing" }
        function requestAccess() { status = "permission" }

        function save(uuid, mode, id, name, reconnect, remember) {
            if (failure) {
                status = failure
                return false
            }
            written = { uuid: uuid, mode: mode, id: id, name: name,
                        reconnect: reconnect, remember: remember }
            return true
        }
    }

    Client.KeyboardDialog {
        id: keyboardDialog
        picker: pickerStub
    }

    TestCase {
        name: "KeyboardDialog"
        when: windowShown

        function stableId(id) {
            return "usb:" + id.toLowerCase().repeat(64)
        }

        function keyboard(id, persistent, busy) {
            return { deviceId: "attach:" + id, stableId: persistent ? stableId(id) : "",
                     label: "Same model", persistent: persistent, busy: busy }
        }

        function init() {
            StreamingPreferences.language = StreamingPreferences.LANG_EN
            pickerStub.saved = { mode: 0, deviceId: "", name: "", reconnect: false }
            pickerStub.available = [keyboard("A", true, false), keyboard("B", true, false)]
            pickerStub.written = null
            pickerStub.lookup = ""
            pickerStub.tested = ""
            pickerStub.status = ""
            pickerStub.failure = ""
            pickerStub.enumerations = 0
        }

        function cleanup() {
            if (keyboardDialog.visible)
                keyboardDialog.reject()
            tryCompare(keyboardDialog, "visible", false)
        }

        function openSettings() {
            keyboardDialog.configure("host-id", "Test host")
            tryCompare(keyboardDialog, "opened", true)
            compare(pickerStub.lookup, "host-id")
            compare(keyboardDialog.pcName, "Test host")
        }

        function field(name) {
            const container = name === "Save" ? keyboardDialog.footer : keyboardDialog.contentItem
            const item = findChild(container, "keyboard" + name)
            verify(item !== null, "Control not found: " + name)
            return item
        }

        // Exercise each real ComboBox handler without depending on popup placement.
        function choose(name, index) {
            const item = field(name)
            verify(item.enabled)
            verify(index >= 0 && index < item.count)
            item.currentIndex = index
            item.activated(index)
        }

        function clickButton(name) {
            const item = field(name)
            verify(item.enabled)
            item.clicked()
        }

        function test_modes() {
            openSettings()
            compare(field("Mode").currentIndex, 0)
            compare(pickerStub.enumerations, 0)
            choose("Mode", 1)
            compare(pickerStub.enumerations, 0)
            verify(!keyboardDialog.dedicated)
            clickButton("Save")
            tryCompare(keyboardDialog, "visible", false)
            compare(pickerStub.written.mode, 1)
            compare(pickerStub.written.uuid, "host-id")
        }

        function test_chooseAndSave() {
            openSettings()
            choose("Mode", 2)
            verify(keyboardDialog.dedicated)
            verify(!field("Save").enabled)
            choose("Device", 1)
            compare(keyboardDialog.selected.deviceId, "attach:B")
            field("Nickname").text = "Second"
            verify(!field("Remember").checked)
            verify(field("Remember").enabled)
            verify(!field("Reconnect").enabled)
            field("Remember").checked = true
            verify(field("Reconnect").enabled)
            field("Reconnect").checked = true
            pickerStub.available = [keyboard("B", true, false), keyboard("A", true, false)]
            keyboardDialog.refresh()
            compare(field("Device").currentIndex, 0)
            compare(keyboardDialog.selected.deviceId, "attach:B")
            clickButton("Save")
            tryCompare(keyboardDialog, "visible", false)
            compare(pickerStub.written.uuid, "host-id")
            compare(pickerStub.written.mode, 2)
            compare(pickerStub.written.id, "attach:B")
            compare(pickerStub.written.remember, true)
            compare(pickerStub.written.name, "Second")
            compare(pickerStub.written.reconnect, true)
        }

        function test_missingKeyboardNeverFallsBack() {
            pickerStub.saved = { mode: 2, deviceId: stableId("B"), name: "Second", reconnect: true }
            openSettings()
            compare(field("Device").currentIndex, 1)
            compare(field("Nickname").text, "Second")
            verify(field("Remember").checked)
            verify(field("Reconnect").checked)
            pickerStub.available = [keyboard("A", true, false)]
            keyboardDialog.refresh()
            verify(!keyboardDialog.selected)
            verify(!field("Save").enabled)
            verify(!field("Test").enabled)
            compare(field("Feedback").text, keyboardDialog.feedback("missing"))
            pickerStub.available = [keyboard("B", true, false)]
            keyboardDialog.refresh()
            compare(keyboardDialog.selected.deviceId, "attach:B")
            verify(field("Save").enabled)
        }

        function test_emptyListAndTemporaryIdentity() {
            pickerStub.available = []
            openSettings()
            choose("Mode", 2)
            verify(!field("Device").enabled)
            verify(!field("Save").enabled)
            verify(field("Feedback").text.length > 0)
            pickerStub.available = [keyboard("A", true, false), keyboard("T", false, false)]
            keyboardDialog.refresh()
            choose("Device", 0)
            field("Nickname").text = "First"
            field("Remember").checked = true
            field("Reconnect").checked = true
            choose("Device", 1)
            compare(field("Nickname").text, "")
            verify(!field("Remember").enabled)
            verify(!field("Remember").checked)
            verify(!field("Reconnect").enabled)
            verify(!field("Reconnect").checked)
            verify(field("Feedback").text.length > 0)
            clickButton("Save")
            compare(pickerStub.written.id, "attach:T")
            compare(pickerStub.written.remember, false)
            compare(pickerStub.written.reconnect, false)
        }

        function test_rememberIsOptIn() {
            openSettings()
            choose("Mode", 2)
            choose("Device", 0)
            verify(!field("Remember").checked)
            verify(!field("Reconnect").enabled)
            clickButton("Save")
            compare(pickerStub.written.id, "attach:A")
            compare(pickerStub.written.remember, false)
            compare(pickerStub.written.reconnect, false)
        }

        function test_temporaryBindingDoesNotFollowSerial() {
            pickerStub.saved = { mode: 2, deviceId: "attach:A", name: "First", reconnect: false }
            openSettings()
            verify(!field("Remember").checked)
            const replugged = keyboard("A", true, false)
            replugged.deviceId = "attach:new"
            pickerStub.available = [replugged]
            keyboardDialog.refresh()
            verify(!keyboardDialog.selected)
            verify(!field("Save").enabled)
        }

        function test_probeAndCancel() {
            pickerStub.saved = { mode: 2, deviceId: "attach:A", name: "First", reconnect: false }
            openSettings()
            clickButton("Test")
            compare(pickerStub.tested, "attach:A")
            verify(keyboardDialog.testing)
            verify(!field("Mode").enabled)
            verify(!field("Device").enabled)
            verify(!field("Save").enabled)
            compare(field("Feedback").text, keyboardDialog.feedback("testing"))
            clickButton("Test")
            compare(pickerStub.status, "")
            clickButton("Test")
            keyboardDialog.reject()
            tryCompare(keyboardDialog, "visible", false)
            compare(pickerStub.status, "")
            compare(pickerStub.written, null)
        }

        function test_failedSaveKeepsDialogOpen() {
            openSettings()
            choose("Mode", 2)
            choose("Device", 0)
            pickerStub.failure = "missing"
            clickButton("Save")
            verify(keyboardDialog.visible)
            compare(pickerStub.written, null)
            compare(field("Feedback").text, keyboardDialog.feedback("missing"))
            pickerStub.failure = "saveError"
            keyboardDialog.refresh()
            clickButton("Save")
            verify(keyboardDialog.visible)
            compare(field("Feedback").text, keyboardDialog.feedback("saveError"))
            compare(pickerStub.written, null)
        }

        function test_feedback() {
            pickerStub.available = [keyboard("B", true, true)]
            pickerStub.saved = { mode: 2, deviceId: "attach:B", name: "Second", reconnect: false }
            openSettings()
            compare(field("Feedback").text, keyboardDialog.feedback("busy"))
            const states = ["verified", "timeout", "permission", "granted", "error"]
            for (let i = 0; i < states.length; ++i) {
                pickerStub.status = states[i]
                verify(field("Feedback").text.length > 0)
                compare(field("Feedback").text, keyboardDialog.feedback(states[i]))
            }
            const english = field("Feedback").text
            StreamingPreferences.language = StreamingPreferences.LANG_JA
            verify(keyboardDialog.ja)
            verify(field("Feedback").text !== english)
        }
    }
}
