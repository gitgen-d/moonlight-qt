#include "keyboardpicker.h"

#include <QGuiApplication>

KeyboardPicker::KeyboardPicker(QObject* parent)
    : QObject(parent)
{
    connect(&m_Timer, &QTimer::timeout, this, &KeyboardPicker::poll);
    connect(qGuiApp, &QGuiApplication::applicationStateChanged, this, [this](Qt::ApplicationState state) {
        if (state != Qt::ApplicationActive && m_Timer.isActive()) {
            cancelTest();
        }
    });
}

KeyboardPicker::~KeyboardPicker()
{
    m_Timer.stop();
    m_Capture.close();
}

QVariantMap KeyboardPicker::binding(const QString& uuid) const
{
    const auto saved = MacKeyboard::loadBinding(uuid);
    return {
        { "mode", static_cast<int>(saved.mode) },
        { "deviceId", saved.id },
        { "name", saved.alias },
        { "reconnect", saved.reconnect }
    };
}

QVariantList KeyboardPicker::devices() const
{
    QVariantList list;
    for (const auto& device : MacKeyboard::devices()) {
        const auto id = QString::fromStdString(device.attachmentId);
        // The stock ComboBox delegate may auto-detect rich text in USB product names.
        auto name = QString::fromStdString(device.name).simplified();
        name.replace('<', QChar(0x2039));
        auto detail = QString::fromStdString(device.detail).simplified();
        detail.replace('<', QChar(0x2039));
        list.append(QVariantMap {
            { "label", name.left(40) + QStringLiteral("  ·  ") + detail },
            { "deviceId", id },
            { "persistent", device.persistent },
            { "stableId", device.persistent ? QString::fromStdString(device.id) : QString() },
            { "busy", MacKeyboard::inUse(id) }
        });
    }
    return list;
}

bool KeyboardPicker::save(const QString& uuid, int mode, const QString& deviceId,
                          const QString& name, bool reconnect, bool remember)
{
    using MacKeyboard::Binding;

    if (uuid.isEmpty() || m_Timer.isActive() ||
        (mode != Binding::Standard && mode != Binding::Disabled && mode != Binding::Dedicated)) {
        return false;
    }

    Binding value;
    value.mode = static_cast<Binding::Mode>(mode);
    if (value.mode == Binding::Dedicated) {
        // The device list may have changed since the dialog was opened.
        for (const auto& device : MacKeyboard::devices()) {
            if (deviceId == QString::fromStdString(device.attachmentId)) {
                if (!value.id.isEmpty()) {
                    finish(QStringLiteral("missing"));
                    return false;
                }
                if (remember && !device.persistent) {
                    finish(QStringLiteral("missing"));
                    return false;
                }
                value.id = remember ? QString::fromStdString(device.id) : deviceId;
                value.alias = name.trimmed().left(40);
                value.reconnect = remember && reconnect;
            }
        }
        if (value.id.isEmpty()) {
            finish(QStringLiteral("missing"));
            return false;
        }
    }

    if (!MacKeyboard::saveBinding(uuid, value)) {
        finish(QStringLiteral("saveError"));
        return false;
    }
    return true;
}

void KeyboardPicker::refreshHelper()
{
    using MacKeyboard::HelperStatus;
    QString next;
    switch (MacKeyboard::helperStatus()) {
    case HelperStatus::Unsupported: next = QStringLiteral("unsupported"); break;
    case HelperStatus::Untrusted: next = QStringLiteral("untrusted"); break;
    case HelperStatus::NotRegistered: next = QStringLiteral("notRegistered"); break;
    case HelperStatus::NotFound: next = QStringLiteral("notFound"); break;
    case HelperStatus::Approval: next = QStringLiteral("approval"); break;
    case HelperStatus::Enabled: next = QStringLiteral("enabled"); break;
    case HelperStatus::Unavailable: next = QStringLiteral("unavailable"); break;
    case HelperStatus::Error: next = QStringLiteral("error"); break;
    }
    if (next != m_HelperStatus) {
        m_HelperStatus = next;
        emit helperStatusChanged();
    }
}

void KeyboardPicker::enableHelper()
{
    cancelTest();
    const bool registered = MacKeyboard::registerHelper();
    refreshHelper();
    if (!registered && m_HelperStatus != QStringLiteral("approval") &&
        m_HelperStatus != QStringLiteral("enabled")) {
        finish(QStringLiteral("helperError"));
    }
}

void KeyboardPicker::disableHelper()
{
    cancelTest();
    const bool removed = MacKeyboard::unregisterHelper();
    refreshHelper();
    if (!removed && m_HelperStatus != QStringLiteral("notRegistered")) {
        finish(QStringLiteral("helperError"));
    }
}

void KeyboardPicker::openHelperSettings()
{
    MacKeyboard::openHelperSettings();
}

void KeyboardPicker::revealHelper()
{
    MacKeyboard::revealHelper();
}

static QString captureError(MacKeyboard::Result result)
{
    using MacKeyboard::Result;
    switch (result) {
    case Result::Missing:
    case Result::Ambiguous: return QStringLiteral("missing");
    case Result::Busy: return QStringLiteral("busy");
    case Result::Permission: return QStringLiteral("permission");
    case Result::Privilege: return QStringLiteral("privilege");
    case Result::HelperPermission: return QStringLiteral("helperPermission");
    case Result::HelperDenied: return QStringLiteral("helperDenied");
    case Result::HelperDisconnected: return QStringLiteral("helperDisconnected");
    case Result::HelperError: return QStringLiteral("helperError");
    default: return QStringLiteral("error");
    }
}

void KeyboardPicker::requestAccess()
{
    cancelTest();
    finish(MacKeyboard::requestPermission() ? QStringLiteral("granted") : QStringLiteral("permission"));
}

void KeyboardPicker::test(const QString& deviceId)
{
    using MacKeyboard::Result;

    cancelTest();
    if (deviceId.isEmpty() || QGuiApplication::applicationState() != Qt::ApplicationActive) {
        return;
    }

    m_Lease = std::make_unique<MacKeyboard::Lease>(deviceId);
    if (!m_Lease->acquired()) {
        finish(QStringLiteral("busy"));
        return;
    }

    // Consume only the first press on the chosen device. No key value is kept or sent.
    m_KeyPressed = false;
    // Include the connection handshake in the probe limit. The server's
    // independent five-second limit begins before it opens the device.
    m_Elapsed.start();
    const auto attachment = deviceId.toStdString();
    const auto result = m_Capture.open(attachment, attachment, true, [this](unsigned, bool down) {
        m_KeyPressed |= down;
    });
    if (result != Result::Active && result != Result::Connecting) {
        finish(captureError(result));
        return;
    }
    m_Timer.start(15);
    m_Status = result == Result::Connecting ? QStringLiteral("connecting") : QStringLiteral("testing");
    emit statusChanged();
}

void KeyboardPicker::poll()
{
    if (m_Elapsed.elapsed() >= 5000) {
        finish(QStringLiteral("timeout"));
        return;
    }
    const auto result = m_Capture.pump();
    if (result == MacKeyboard::Result::Connecting) {
        return;
    }
    if (result != MacKeyboard::Result::Active) {
        finish(captureError(result));
    }
    else if (m_Status == QStringLiteral("connecting")) {
        m_Status = QStringLiteral("testing");
        emit statusChanged();
    }
    else if (m_KeyPressed) {
        finish(QStringLiteral("verified"));
    }
}

void KeyboardPicker::cancelTest()
{
    finish(QString());
}

void KeyboardPicker::finish(const QString& status)
{
    m_Timer.stop();
    m_Capture.close();
    m_Lease.reset();
    if (m_Status != status) {
        m_Status = status;
        emit statusChanged();
    }
}
