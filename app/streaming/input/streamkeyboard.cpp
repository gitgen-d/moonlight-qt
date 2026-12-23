#include "streamkeyboard.h"
#include "input.h"

#include <QLocale>

namespace MacKeyboard {

static Route::Mode routeMode(Binding::Mode mode)
{
    switch (mode) {
    case Binding::Standard: return Route::Mode::Standard;
    case Binding::Dedicated: return Route::Mode::Dedicated;
    default: return Route::Mode::Disabled;
    }
}

static QString label(const char* english, const char* japanese)
{
    return QString::fromUtf8(QLocale::system().language() == QLocale::Japanese ? japanese : english);
}

StreamKeyboard::StreamKeyboard(const QString& uuid, SDL_Window* window, SdlInputHandler& handler)
    : m_Binding(loadBinding(uuid)),
      m_Window(window),
      m_Handler(handler),
      m_Title(QString::fromUtf8(SDL_GetWindowTitle(window))),
      m_Route(routeMode(m_Binding.mode), [this](unsigned usage, bool down, unsigned mods) {
          forward(usage, down, mods);
      })
{
    // This must be in effect before the first mouse capture, even if opening
    // the selected keyboard later fails.
    m_Handler.setSystemKeyboardEnabled(m_Route.forwardsSystemKeys());
}

StreamKeyboard::~StreamKeyboard()
{
    stop();
}

void StreamKeyboard::setStatus(const QString& status)
{
    const QString title = m_Title + QStringLiteral("  ·  ") + status;
    if (title != QString::fromUtf8(SDL_GetWindowTitle(m_Window))) {
        SDL_SetWindowTitle(m_Window, title.toUtf8().constData());
    }
}

void StreamKeyboard::start()
{
    if (m_Binding.mode == Binding::Disabled) {
        setStatus(label("Keyboard off", "キーボード無効"));
    }
    else if (m_Binding.mode == Binding::Dedicated) {
        connectDevice();
    }
}

void StreamKeyboard::connectDevice()
{
    m_Retry = false;
    const std::string id = m_Binding.id.toStdString();
    // Resolve and lease the current USB attachment, even for a remembered
    // identity. The second scan inside open() must find that exact attachment.
    std::string attachment;
    auto result = resolve(id, attachment);
    if (result != Result::Active) {
        reportFailure(result);
        return;
    }
    auto lease = std::make_unique<Lease>(QString::fromStdString(attachment));
    if (!lease->acquired()) {
        reportFailure(Result::Busy);
        return;
    }
    result = m_Capture.open(id, attachment, false, [this](unsigned usage, bool down) {
        m_Route.input(usage, down);
    });

    if (result == Result::Active || result == Result::Connecting) {
        m_Lease = std::move(lease);
        m_Active = true;
        m_Connecting = result == Result::Connecting;
        if (m_Connecting) {
            setStatus(label("Connecting keyboard helper", "専有ヘルパーに接続中"));
        }
        else {
            ready();
        }
        return;
    }
    m_Capture.close();
    reportFailure(result);
}

void StreamKeyboard::ready()
{
    m_Connecting = false;
    m_Route.setConnected(true);
    setStatus(m_Binding.alias.isEmpty() ? label("Dedicated keyboard", "専用キーボード") : m_Binding.alias);
}

void StreamKeyboard::reportFailure(Result result)
{
    switch (result) {
    case Result::Connecting:
    case Result::Active: return;
    case Result::Missing:
        m_Retry = m_Binding.reconnect && persistentId(m_Binding.id.toStdString());
        setStatus(m_Retry ? label("Waiting for keyboard", "キーボードの再接続待ち")
                          : label("Keyboard missing", "キーボード未接続"));
        break;
    case Result::Ambiguous:
        setStatus(label("Reselect keyboard", "キーボードの再指定が必要"));
        break;
    case Result::Busy:
        setStatus(label("Keyboard busy", "キーボード使用中"));
        break;
    case Result::Permission:
        setStatus(label("Check Input Monitoring", "入力監視の許可が必要"));
        break;
    case Result::Privilege:
        setStatus(label("Keyboard helper required", "専有ヘルパーが必要"));
        break;
    case Result::HelperPermission:
        setStatus(label("Check helper Input Monitoring", "ヘルパーの入力監視を確認"));
        break;
    case Result::HelperDenied:
        setStatus(label("Check session and helper approval", "ログイン状態とヘルパーの承認を確認"));
        break;
    case Result::HelperDisconnected:
    case Result::HelperError:
        setStatus(label("Keyboard helper unavailable", "専有ヘルパーに接続できません"));
        break;
    case Result::Error:
        setStatus(label("Keyboard unavailable", "キーボードを開けません"));
        break;
    }
    m_NextAttempt = Clock::now() + std::chrono::seconds(1);
}

void StreamKeyboard::stop()
{
    m_Retry = false;
    if (m_Active) {
        m_Active = false;
        m_Connecting = false;
        m_Route.setConnected(false);
        m_Capture.close();
        m_Lease.reset();
    }
}

int StreamKeyboard::pump()
{
    if (m_Active) {
        const auto result = m_Capture.pump();
        if (m_Connecting && result == Result::Active) {
            ready();
        }
        else if (result != Result::Active && result != Result::Connecting) {
            stop();
            reportFailure(result);
        }
    }
    else if (m_Retry && Clock::now() >= m_NextAttempt) {
        connectDevice();
    }

    // Keep the usual SDL wait budget when this opt-in feature is inactive.
    return m_Active ? 2 : (m_Retry ? 250 : 1000);
}

bool StreamKeyboard::consumeLocal(const SDL_KeyboardEvent& event)
{
    if (m_Route.forwardsSystemKeys()) {
        return false;
    }

    // The laptop's keys may control Moonlight locally, but can never generate
    // host input (including the clipboard shortcut) in either isolated mode.
    const auto mods = event.keysym.mod;
    if (event.type == SDL_KEYDOWN && !event.repeat &&
        (SDL_GetWindowFlags(m_Window) & SDL_WINDOW_INPUT_FOCUS) &&
        (mods & KMOD_CTRL) && (mods & KMOD_ALT) && (mods & KMOD_SHIFT)) {
        switch (event.keysym.scancode) {
        case SDL_SCANCODE_K:
            if (m_Binding.mode == Binding::Dedicated) {
                if (m_Active || m_Retry) {
                    stop();
                    setStatus(label("Keyboard paused", "キーボード一時停止"));
                }
                else {
                    connectDevice();
                }
            }
            break;
        default:
            m_Handler.handleLocalShortcut(event.keysym.scancode);
            break;
        }
    }
    return true;
}

void StreamKeyboard::forward(unsigned usage, bool down, unsigned modifiers)
{
    // SDL keyboard scancodes in the supported ranges use USB usage page 7.
    // Construct an event for Moonlight's existing Windows VK mapper only.
    // Never insert it into SDL's queue or the macOS input stream.
    static constexpr Uint16 flags[] = {
        KMOD_LCTRL, KMOD_LSHIFT, KMOD_LALT, KMOD_LGUI,
        KMOD_RCTRL, KMOD_RSHIFT, KMOD_RALT, KMOD_RGUI
    };
    SDL_KeyboardEvent event{};
    event.type = down ? SDL_KEYDOWN : SDL_KEYUP;
    event.state = down ? SDL_PRESSED : SDL_RELEASED;
    event.keysym.scancode = static_cast<SDL_Scancode>(usage);
    for (unsigned i = 0; i < 8; ++i) {
        if (modifiers & (1u << i)) {
            event.keysym.mod |= flags[i];
        }
    }
    m_Handler.handleKeyEvent(&event, true);
}

} // namespace MacKeyboard
