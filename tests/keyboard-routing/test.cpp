#include "../../app/streaming/input/keyboardroute.h"

#include <cstdlib>
#include <iostream>
#include <limits>
#include <tuple>
#include <vector>

namespace {
using MacKeyboard::Route;
using Mode = Route::Mode;
using Events = std::vector<std::tuple<unsigned, bool, unsigned>>;

void check(bool ok, const char* description)
{
    if (!ok) {
        std::cerr << "FAIL: " << description << '\n';
        std::exit(EXIT_FAILURE);
    }
}

// One input handler per streaming process. Tests never send real key events.
struct Session {
    Events events;
    Route route;

    explicit Session(Mode mode = Mode::Dedicated)
        : route(mode, [this](unsigned usage, bool down, unsigned modifiers) {
              events.emplace_back(usage, down, modifiers);
          }) {}

    void loseFocus() {
        if (route.releasesOnFocusLoss()) {
            route.reset();
        }
    }
};

void modes()
{
    for (auto mode : {Mode::Standard, Mode::Disabled, Mode::Dedicated}) {
        Session s(mode);
        check(s.route.forwardsSystemKeys() == (mode == Mode::Standard), "SDL routing");
        check(s.route.releasesOnFocusLoss() == (mode == Mode::Standard), "focus policy");
        s.route.input(4, true);
        check(s.events.empty(), "no input before capture");
        s.route.setConnected(true);
        s.route.input(4, true);
        s.route.input(4, false);
        s.route.setConnected(false);
        const Events expected{{4, true, 0}, {4, false, 0}};
        check(s.events == (mode == Mode::Dedicated ? expected : Events{}), "mode isolation");
    }
}

void independentSessions()
{
    Session a, b;
    a.route.setConnected(true);
    b.route.setConnected(true);
    a.route.input(0xe1, true); // Left Shift
    a.route.input(0x1d, true); // Z
    a.loseFocus();
    b.route.input(0x1d, true);
    a.route.input(0x1d, true); // Duplicate report, not a new press
    b.route.setConnected(false);
    a.loseFocus();
    check(a.events == Events{{0xe1, true, 2}, {0x1d, true, 2}}, "hold across focus switch");
    check(b.events == Events{{0x1d, true, 0}, {0x1d, false, 0}}, "isolated modifiers and detach");
    a.route.input(0xe1, false);
    a.route.input(0x1d, false);
    a.route.input(0x1d, false);
    check(a.events == Events{{0xe1, true, 2}, {0x1d, true, 2},
                             {0xe1, false, 0}, {0x1d, false, 0}}, "independent releases");
}

void modifiers()
{
    Session s;
    s.route.setConnected(true);
    Events expected;
    unsigned mask = 0;
    for (unsigned i = 0; i < 8; ++i) {
        s.route.input(0xe0 + i, true);
        mask |= 1u << i;
        expected.emplace_back(0xe0 + i, true, mask);
    }
    for (unsigned i = 0; i < 8; ++i) {
        s.route.input(0xe0 + i, false);
        mask &= ~(1u << i);
        expected.emplace_back(0xe0 + i, false, mask);
    }
    check(s.events == expected, "all eight modifier bits sampled after each transition");
}

void lifecycle()
{
    Session s;
    s.route.setConnected(true);
    s.route.input(0xe4, true);
    s.route.input(0x4f, true);
    s.route.setConnected(false);
    s.route.setConnected(false);
    s.route.reset();
    s.route.input(0x4f, true);
    // Release ordering is unspecified. The modifier mask must follow the chosen order.
    check(s.events == Events{{0xe4, true, 16}, {0x4f, true, 16},
                             {0x4f, false, 16}, {0xe4, false, 0}} ||
          s.events == Events{{0xe4, true, 16}, {0x4f, true, 16},
                             {0xe4, false, 0}, {0x4f, false, 0}}, "exactly one release per held key");

    s.events.clear();
    s.route.setConnected(true);
    s.route.input(0x4f, false); // Late key-up
    s.route.input(0x4f, true);
    s.route.reset();
    s.route.reset();
    s.route.input(0x4f, true);
    s.route.input(0x4f, false);
    check(s.events == Events{{0x4f, true, 0}, {0x4f, false, 0},
                             {0x4f, true, 0}, {0x4f, false, 0}}, "fresh reconnect and reusable reset");
}

void usageFilter()
{
    Session s;
    s.route.setConnected(true);
    for (auto usage : {0u, 1u, 2u, 3u, 0xa5u, 0xdfu, 0xe8u, 0xffu, 0x100u,
                       0x104u, std::numeric_limits<unsigned>::max()}) {
        s.route.input(usage, true);
        s.route.input(usage, false);
    }
    check(s.events.empty(), "ignore errors, reserved and oversized usages before indexing");
    for (unsigned usage = 4; usage <= 0xa4; ++usage) {
        s.events.clear();
        s.route.input(usage, false);
        s.route.input(usage, true);
        s.route.input(usage, true);
        s.route.input(usage, false);
        s.route.input(usage, false);
        check(s.events == Events{{usage, true, 0}, {usage, false, 0}}, "one down/up per key");
    }
}
} // namespace

int main()
{
    modes();
    independentSessions();
    modifiers();
    lifecycle();
    usageFilter();
    std::cout << "Keyboard routing checks passed\n";
}
