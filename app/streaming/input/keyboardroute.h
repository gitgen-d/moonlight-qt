#pragma once

#include <bitset>
#include <functional>
#include <utility>

namespace MacKeyboard {

// One route per streaming session. No dependency on the process-wide keyboard
// state, including the state of modifiers on other keyboards.
class Route
{
public:
    enum class Mode { Standard, Disabled, Dedicated };
    using Send = std::function<void(unsigned usage, bool down, unsigned modifiers)>;

    Route(Mode mode, Send send) : m_Mode(mode), m_Send(std::move(send)) {}

    bool forwardsSystemKeys() const { return m_Mode == Mode::Standard; }
    bool releasesOnFocusLoss() const { return m_Mode == Mode::Standard; }

    void setConnected(bool active)
    {
        if (!active) {
            reset();
        }
        m_Connected = active;
    }

    void input(unsigned usage, bool down)
    {
        if (m_Mode != Mode::Dedicated || !m_Connected ||
            !((usage >= 4 && usage <= 0xa4) || (usage >= 0xe0 && usage <= 0xe7)) ||
            m_Down[usage] == down) {
            return;
        }

        m_Down.set(usage, down);
        if (usage >= 0xe0) {
            const unsigned bit = 1u << (usage - 0xe0);
            m_Modifiers = down ? (m_Modifiers | bit) : (m_Modifiers & ~bit);
        }
        m_Send(usage, down, m_Modifiers);
    }

    void reset()
    {
        // Release ordinary keys before their modifiers while the host is live.
        for (unsigned usage = 4; usage < m_Down.size(); ++usage) {
            if (m_Down[usage]) {
                input(usage, false);
            }
        }
    }

private:
    const Mode m_Mode;
    Send m_Send;
    bool m_Connected = false;
    std::bitset<0xe8> m_Down;
    unsigned m_Modifiers = 0;
};

} // namespace MacKeyboard
