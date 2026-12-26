#pragma once

#include <QLockFile>
#include <QString>
#include <memory>

namespace MacKeyboard {

struct Binding {
    enum Mode { Standard, Disabled, Dedicated };
    Mode mode = Standard;
    QString id;
    QString alias;
    bool reconnect = false;
};

Binding loadBinding(const QString& uuid);
bool saveBinding(const QString& uuid, const Binding& binding);

// The UI hint is advisory. Streaming and identification must both acquire a
// lease *and* succeed at the exclusive OS open before accepting any keys.
bool inUse(const QString& id);

class Lease
{
public:
    explicit Lease(const QString& id);
    ~Lease();
    bool acquired() const;

private:
    std::unique_ptr<QLockFile> m_Lock;
};

} // namespace MacKeyboard
