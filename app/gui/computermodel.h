#pragma once

#include "backend/computermanager.h"
#include "streaming/session.h"

#include <QAbstractListModel>
#include <QVector>

class ComputerModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(QObject* keyboardPicker READ keyboardPicker CONSTANT)

    enum Roles
    {
        NameRole = Qt::UserRole,
        OnlineRole,
        PairedRole,
        BusyRole,
        WakeableRole,
        StatusUnknownRole,
        ServerSupportedRole,
        DetailsRole,
        UuidRole
    };

public:
    explicit ComputerModel(QObject* object = nullptr);

    QObject* keyboardPicker() const { return m_KeyboardPicker; }

    // Must be called before any QAbstractListModel functions
    Q_INVOKABLE void initialize(ComputerManager* computerManager);

    QVariant data(const QModelIndex &index, int role) const override;

    int rowCount(const QModelIndex &parent) const override;

    virtual QHash<int, QByteArray> roleNames() const override;

    Q_INVOKABLE void deleteComputer(QString uuid);

    Q_INVOKABLE QString generatePinString();

    Q_INVOKABLE void pairComputer(int computerIndex, QString pin);

    Q_INVOKABLE void testConnectionForComputer(int computerIndex);

    Q_INVOKABLE void wakeComputer(int computerIndex);

    Q_INVOKABLE void renameComputer(QString uuid, QString name);

    Q_INVOKABLE Session* createSessionForCurrentGame(int computerIndex);

signals:
    void pairingCompleted(QVariant error);
    void connectionTestCompleted(int result, QString blockedPorts);

private slots:
    void handleComputerStateChanged(QSharedPointer<NvComputer> computer);

    void handlePairingCompleted(QSharedPointer<NvComputer> computer, QString error);

private:
    QVector<QSharedPointer<NvComputer>> m_Computers;
    ComputerManager* m_ComputerManager;
    QObject* m_KeyboardPicker = nullptr;
    QString m_PairingComputerUuid;
};
