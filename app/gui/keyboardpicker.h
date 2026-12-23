#pragma once

#include <QElapsedTimer>
#include <QObject>
#include <QTimer>
#include <QVariant>

#include <memory>

#include "streaming/input/keyboardbinding.h"
#include "streaming/input/mackeyboard.h"

// Only created on macOS. Enumerating or editing a binding never grabs a keyboard.
class KeyboardPicker final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)

public:
    explicit KeyboardPicker(QObject* parent);
    ~KeyboardPicker() override;

    QString status() const { return m_Status; }
    Q_INVOKABLE QVariantMap binding(const QString& uuid) const;
    Q_INVOKABLE QVariantList devices() const;
    Q_INVOKABLE bool save(const QString& uuid, int mode, const QString& deviceId,
                          const QString& name, bool reconnect, bool remember);
    Q_INVOKABLE void requestAccess();
    Q_INVOKABLE void test(const QString& deviceId);
    Q_INVOKABLE void cancelTest();

signals:
    void statusChanged();

private:
    void finish(const QString& status);
    void poll();

    QString m_Status;
    QTimer m_Timer;
    QElapsedTimer m_Elapsed;
    bool m_KeyPressed = false;
    std::unique_ptr<MacKeyboard::Lease> m_Lease;
    MacKeyboard::Capture m_Capture;
};
