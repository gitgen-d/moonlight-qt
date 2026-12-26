#pragma once

#include "mackeyboard.h"

#include <charconv>
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>

namespace MacKeyboard {

// Called on one helper thread. Tokens and peer UIDs come from the server,
// never from the request. Expiry stops delivery but does not free a slot:
// the caller must close the physical device before calling release().
class LeasePolicy
{
public:
    using Tick = uint64_t; // Continuous monotonic milliseconds, including sleep.

    static bool validRequest(const std::string& attachment, const std::string& selection)
    {
        // Match the boot UUID and canonical decimal registry ID in mackeyboard.cpp.
        constexpr std::size_t prefix = sizeof("attach:") - 1;
        constexpr std::size_t uuidLength = 36;
        constexpr std::size_t firstDigit = prefix + uuidLength + 1;
        if (attachment.size() <= firstDigit || attachment.size() > firstDigit + 20 ||
            attachment.compare(0, prefix, "attach:") != 0 ||
            attachment[firstDigit - 1] != ':' || attachment[firstDigit] == '0') {
            return false;
        }

        bool nonzero = false;
        for (std::size_t i = 0; i < uuidLength; ++i) {
            const char c = attachment[prefix + i];
            if (i == 8 || i == 13 || i == 18 || i == 23) {
                if (c != '-') {
                    return false;
                }
            }
            else {
                if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
                    return false;
                }
                nonzero = nonzero || c != '0';
            }
        }

        uint64_t registryId = 0;
        const char* end = attachment.data() + attachment.size();
        const auto parsed = std::from_chars(attachment.data() + firstDigit, end, registryId);
        return nonzero && parsed.ec == std::errc{} && parsed.ptr == end && registryId != 0 &&
               (selection == attachment || persistentId(selection));
    }

    bool acquire(uint64_t token, uint32_t uid, uint32_t consoleUid,
                 const std::string& attachment, const std::string& selection, bool probe, Tick now)
    {
        if (token == 0 || uid == 0 || uid == UINT32_MAX || uid != consoleUid ||
            m_Leases.size() >= 8 || !validRequest(attachment, selection)) {
            return false;
        }

        // A UUID may use either hex case. Both spellings reserve the same device.
        std::string key = attachment;
        for (char& c : key) {
            if (c >= 'A' && c <= 'F') {
                c += 'a' - 'A';
            }
        }
        for (const auto& entry : m_Leases) {
            if (entry.second.attachment == key) {
                return false;
            }
        }
        return m_Leases.emplace(token, Lease{uid, key, probe, now, now}).second;
    }

    bool valid(uint64_t token, uint32_t consoleUid, Tick now) const
    {
        const auto it = m_Leases.find(token);
        if (it == m_Leases.end()) {
            return false;
        }
        const auto& lease = it->second;
        return lease.uid == consoleUid && now >= lease.renewed &&
               now - lease.renewed < 2000 && (!lease.probe || now - lease.started < 5000);
    }

    bool renew(uint64_t token, uint32_t consoleUid, Tick now)
    {
        if (!valid(token, consoleUid, now)) {
            return false;
        }
        m_Leases.at(token).renewed = now;
        return true;
    }

    void release(uint64_t token)
    {
        m_Leases.erase(token);
    }

private:
    struct Lease {
        uint32_t uid;
        std::string attachment;
        bool probe;
        Tick started;
        Tick renewed;
    };
    std::map<uint64_t, Lease> m_Leases;
};

} // namespace MacKeyboard
