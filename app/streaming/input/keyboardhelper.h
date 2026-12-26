#pragma once

#include "mackeyboard.h"

namespace MacKeyboard {

enum class HelperStatus {
    Unsupported, Untrusted, NotRegistered, NotFound, Approval, Enabled, Unavailable, Error
};

// These operations run only in the GUI process. Never register on startup.
HelperStatus helperStatus();
bool registerHelper();
bool unregisterHelper();
void openHelperSettings();
void revealHelper();

// User-side capture. One live session or one short identification test per
// connection. Only pump() may call the event sink on the caller's thread.
class KeyboardSource final
{
public:
    KeyboardSource();
    ~KeyboardSource();
    KeyboardSource(const KeyboardSource&) = delete;
    KeyboardSource& operator=(const KeyboardSource&) = delete;

    Result open(const std::string& id, const std::string& attachment, bool probe,
                std::function<void(unsigned, bool)> sink);
    Result pump();
    void close();

private:
    struct State;
    std::unique_ptr<State> m_State;
};

} // namespace MacKeyboard
