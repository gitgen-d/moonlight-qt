#pragma once

#include "mackeyboard.h"

#include <cstddef>
#include <set>

namespace MacKeyboard::Identity {

// One entry per physical USB device, even for a composite keyboard.
struct Entry {
    std::string serialId;
    std::string attachmentId;
};

inline bool usableSerial(const std::string& serial)
{
    return serial.find_first_not_of("0 -") != std::string::npos &&
           serial.find_first_not_of("Ff -") != std::string::npos;
}

// Once a conflicting serial is observed it cannot authorize automatic
// selection in this process, even if one of the devices disappears.
class History {
public:
    void markAmbiguous(const std::string& id)
    {
        if (persistentId(id)) {
            m_Ambiguous.insert(id);
        }
    }

    void observe(const std::vector<Entry>& entries)
    {
        std::set<std::string> seen;
        for (const auto& entry : entries) {
            if (!entry.serialId.empty() && !seen.insert(entry.serialId).second) {
                m_Ambiguous.insert(entry.serialId);
            }
        }
    }

    const std::string& preferred(const Entry& entry) const
    {
        return persistentId(entry.serialId) && !m_Ambiguous.count(entry.serialId) ?
               entry.serialId : entry.attachmentId;
    }

    Result select(const std::vector<Entry>& entries, const std::string& id, std::size_t& index,
                  const std::string& leasedAttachment = {}) const
    {
        if (id.empty()) {
            return Result::Missing;
        }
        if (m_Ambiguous.count(id)) {
            return Result::Ambiguous;
        }
        Result result = Result::Missing;
        for (std::size_t i = 0; i < entries.size(); ++i) {
            if (id == entries[i].attachmentId || id == preferred(entries[i])) {
                if (result == Result::Active) {
                    return Result::Ambiguous;
                }
                index = i;
                result = Result::Active;
            }
        }
        // Re-check both the selected identity and the lease after rescanning.
        // Even the same keyboard needs a new lease if it was replugged.
        if (result == Result::Active && !leasedAttachment.empty() &&
            entries[index].attachmentId != leasedAttachment) {
            return Result::Missing;
        }
        return result;
    }

private:
    std::set<std::string> m_Ambiguous;
};

#ifdef MOONLIGHT_KEYBOARD_PORTABLE
// Implemented on the Qt side only. The privileged helper has no preferences.
void syncDuplicateHistory(History& history, std::vector<Entry>& entries);
#endif

} // namespace MacKeyboard::Identity
