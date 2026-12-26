#pragma once

#include "keyboardbinding.h"
#include "keyboardroute.h"
#include "keyboardhelper.h"
#include "SDL_compat.h"

#include <chrono>
#include <memory>

class SdlInputHandler;

namespace MacKeyboard {

// Only the streaming thread dispatches events to the input handler.
// Qt timers cannot run in Moonlight's SDL loop.
class StreamKeyboard
{
public:
    StreamKeyboard(const QString& uuid, SDL_Window* window, SdlInputHandler& handler);
    ~StreamKeyboard();
    StreamKeyboard(const StreamKeyboard&) = delete;
    StreamKeyboard& operator=(const StreamKeyboard&) = delete;

    void start();
    void stop();
    int pump();
    bool consumeLocal(const SDL_KeyboardEvent& event);
    bool releaseOnBlur() const { return m_Route.releasesOnFocusLoss(); }

private:
    using Clock = std::chrono::steady_clock;
    void connectDevice();
    void reportFailure(Result result);
    void ready();
    void setStatus(const QString& status);
    void forward(unsigned usage, bool down, unsigned modifiers);

    const Binding m_Binding;
    SDL_Window* const m_Window;
    SdlInputHandler& m_Handler;
    const QString m_Title;
    Route m_Route;
    std::unique_ptr<Lease> m_Lease;
    KeyboardSource m_Capture;
    bool m_Active = false;
    bool m_Connecting = false;
    bool m_Retry = false;
    Clock::time_point m_NextAttempt{};
};

} // namespace MacKeyboard
