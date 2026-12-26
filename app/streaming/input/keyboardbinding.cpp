#include "keyboardbinding.h"
#include "mackeyboard.h"
#include "mackeyboardidentity.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QSettings>
#include <QStandardPaths>
#include <QVariant>

namespace MacKeyboard {

#ifdef MOONLIGHT_KEYBOARD_PORTABLE
static bool usableProfile(QSettings& settings)
{
    const QFileInfo profile(settings.fileName());
    return settings.format() == QSettings::IniFormat && profile.isFile() && !profile.isSymLink() &&
           profile.isReadable() && settings.isWritable();
}

void Identity::syncDuplicateHistory(History& history, std::vector<Entry>& entries)
{
    // A failed read must not make a serial appear unique. Keep the attachment
    // selectable and preserve the in-memory collision history for a later retry.
    const auto temporaryOnly = [&entries] {
        for (auto& entry : entries) {
            entry.serialId.clear();
        }
    };
    QSettings settings;
    settings.setFallbacksEnabled(false);
    if (!usableProfile(settings)) {
        return temporaryOnly();
    }
    settings.sync();
    if (settings.status() != QSettings::NoError) {
        return temporaryOnly();
    }
    // QSettings locks and merges INI updates. Only add individual markers,
    // never replace the set observed by other running instances.
    const auto marker = [](const Entry& entry) {
        return QStringLiteral("KeyboardDuplicate/") + QString::fromStdString(entry.serialId.substr(4));
    };
    for (const auto& entry : entries) {
        if (persistentId(entry.serialId) && history.preferred(entry) == entry.attachmentId &&
            !settings.contains(marker(entry))) {
            settings.setValue(marker(entry), true);
        }
    }
    settings.sync();
    // Inspect the merged view, including markers just committed by a peer.
    for (const auto& entry : entries) {
        if (persistentId(entry.serialId) && settings.contains(marker(entry))) {
            history.markAmbiguous(entry.serialId);
        }
    }
    if (settings.status() != QSettings::NoError) {
        temporaryOnly();
    }
}
#endif

static QString bindingKey(const QString& uuid)
{
    // Host names and IPs may change. Keep one atomic record outside the
    // host arrays rewritten by ComputerManager, with no path separators.
    return QStringLiteral("KeyboardBindings/v1/") + QString::fromLatin1(uuid.toUtf8().toHex());
}

Binding loadBinding(const QString& uuid)
{
    const Binding disabled{Binding::Disabled, {}, {}, false};
    if (uuid.isEmpty()) {
#ifdef MOONLIGHT_KEYBOARD_PORTABLE
        return disabled;
#else
        return {};
#endif
    }

    QSettings settings;
    settings.setFallbacksEnabled(false);
#ifdef MOONLIGHT_KEYBOARD_PORTABLE
    // A lost profile must not silently re-enable system keyboard forwarding.
    if (!usableProfile(settings)) {
        return disabled;
    }
#endif
    settings.sync();
    const QString key = bindingKey(uuid);
    const QVariant value = settings.value(key);
    if (settings.status() != QSettings::NoError) {
        return disabled;
    }
    if (!value.isValid()) {
        // An explicit @Invalid() entry must not restore standard input.
        return settings.contains(key) ? disabled : Binding{};
    }

    // A malformed or obsolete explicit assignment must never silently enable
    // forwarding from the laptop keyboard.
    const QVariantMap record = value.toMap();
    const QString id = record.value(QStringLiteral("id")).toString();
    // Early builds stored serial-derived IDs without an explicit opt-in.
    // Those settings cannot silently authorize a different USB attachment.
    const auto optedIn = [](const QVariant& flag) {
        // QVariant::toBool() also accepts arbitrary nonempty strings.
        return flag.userType() == QMetaType::Bool && flag.toBool();
    };
    const bool remembered = persistentId(id.toStdString()) &&
                            optedIn(record.value(QStringLiteral("remember")));
    if (record.value(QStringLiteral("mode")).toString() != QStringLiteral("dedicated") ||
        (!remembered && !id.startsWith(QStringLiteral("attach:")))) {
        return disabled;
    }
    return {Binding::Dedicated, id, record.value(QStringLiteral("alias")).toString(),
            optedIn(record.value(QStringLiteral("reconnect"))) && remembered};
}

bool saveBinding(const QString& uuid, const Binding& binding)
{
    if (uuid.isEmpty()) {
        return false;
    }
    QSettings settings;
    settings.setFallbacksEnabled(false);
#ifdef MOONLIGHT_KEYBOARD_PORTABLE
    if (!usableProfile(settings)) {
        return false;
    }
#endif
    const QString key = bindingKey(uuid);
    if (binding.mode == Binding::Standard) {
        settings.remove(key);
    }
    else if (binding.mode == Binding::Disabled) {
        settings.setValue(key, QVariantMap{{QStringLiteral("mode"), QStringLiteral("disabled")}});
    }
    else {
        const bool remembered = persistentId(binding.id.toStdString());
        if (!remembered && !binding.id.startsWith(QStringLiteral("attach:"))) {
            return false;
        }
        settings.setValue(key, QVariantMap{
            {QStringLiteral("mode"), QStringLiteral("dedicated")},
            {QStringLiteral("id"), binding.id},
            {QStringLiteral("alias"), binding.alias.trimmed().left(64)},
            {QStringLiteral("remember"), remembered},
            {QStringLiteral("reconnect"), binding.reconnect && remembered}
        });
    }
    settings.sync();
    return settings.status() == QSettings::NoError;
}

static QString lockPath(const QString& id)
{
    const QString root = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
    if (root.isEmpty() || id.isEmpty()) {
        return {};
    }
    const QByteArray name = QCryptographicHash::hash(id.toUtf8(), QCryptographicHash::Sha256).toHex();
    return root + QStringLiteral("/keyboard-leases/") + QString::fromLatin1(name) + QStringLiteral(".lock");
}

Lease::Lease(const QString& id)
{
    const QString path = lockPath(id);
    if (path.isEmpty() || !QDir().mkpath(QFileInfo(path).absolutePath())) {
        return;
    }
    m_Lock = std::make_unique<QLockFile>(path);
    m_Lock->setStaleLockTime(0);
    m_Lock->tryLock(0);
}

Lease::~Lease() = default;

bool Lease::acquired() const
{
    return m_Lock && m_Lock->isLocked();
}

bool inUse(const QString& id)
{
    const QString path = lockPath(id);
    if (path.isEmpty() || !QFileInfo::exists(path)) {
        return false;
    }
    // A previous instance may have crashed. Let QLockFile validate the
    // owning process rather than assuming the existence of a live owner.
    QLockFile probe(path);
    probe.setStaleLockTime(0);
    return !probe.tryLock(0);
}

} // namespace MacKeyboard
