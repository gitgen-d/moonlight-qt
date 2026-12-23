#pragma once

#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace MacKeyboard {

struct Device {
    std::string id;
    std::string name;
    std::string detail;
    bool persistent;
    // Also expose the exact USB attachment. UI snapshots and leases must
    // always refer to this instance, even when a serial is remembered.
    std::string attachmentId;
};

// Also the v1 XPC result codes. Never turn an unknown reply into success.
enum class Result : int {
    Active = 0, Missing, Ambiguous, Busy, Permission, Error, Privilege,
    HelperDisconnected, HelperDenied, HelperError, HelperPermission,
    Connecting // local-only, never accepted as a response on the wire
};

// Enumeration reads metadata only. Ask for Input Monitoring from a UI action.
std::vector<Device> devices();
Result resolve(const std::string& id, std::string& attachment);
bool requestPermission();
bool hasPermission();

inline bool persistentId(const std::string& id)
{
    return id.size() == 68 && id.compare(0, 4, "usb:") == 0 &&
           id.find_first_not_of("0123456789abcdef", 4) == std::string::npos;
}

// Create, open, pump and close on the same thread. The callback runs inside
// pump(). Release held keys and close on failure. Only device removal is
// eligible for automatic reconnection.
class Capture {
public:
    Capture();
    ~Capture();
    Capture(const Capture&) = delete;
    Capture& operator=(const Capture&) = delete;

    Result open(const std::string& id, std::function<void(unsigned, bool)> callback,
                const std::string& leasedAttachment = {});
    Result pump();
    void close();

private:
    struct State;
    std::shared_ptr<State> m_State;
};

} // namespace MacKeyboard
