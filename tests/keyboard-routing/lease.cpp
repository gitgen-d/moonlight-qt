#include "../../app/streaming/input/keyboardleasepolicy.h"

#include <cassert>
#include <iostream>

int main()
{
    using MacKeyboard::LeasePolicy;
    const std::string prefix = "attach:abcdef12-3456-4789-8abc-0123456789ab:";
    const std::string a = prefix + "1";
    const std::string b = prefix + "2";
    const std::string upper = "attach:ABCDEF12-3456-4789-8ABC-0123456789AB:1";
    const std::string serial = "usb:" + std::string(64, 'a');
    constexpr uint32_t user = 501;
    constexpr uint32_t other = 502;

    assert(LeasePolicy::validRequest(a, a));
    assert(LeasePolicy::validRequest(upper, serial));
    assert(LeasePolicy::validRequest(prefix + "18446744073709551615", serial));
    assert(!LeasePolicy::validRequest(a, b));
    assert(!LeasePolicy::validRequest(a, ""));
    assert(!LeasePolicy::validRequest(a, serial + "a"));
    assert(!LeasePolicy::validRequest(a, "usb:" + std::string(64, 'g')));
    assert(!LeasePolicy::validRequest(serial, serial));
    for (const char* suffix : {"", "0", "01", "-1", "+1", " 1", "1 ", "1:2",
                               "18446744073709551616", "123456789012345678901"}) {
        assert(!LeasePolicy::validRequest(prefix + suffix, serial));
    }
    assert(!LeasePolicy::validRequest(a + '\0', serial));
    assert(!LeasePolicy::validRequest("attach:00000000-0000-0000-0000-000000000000:1", serial));
    assert(!LeasePolicy::validRequest("attach:abcdef12-3456-4789-8abc-0123456789ag:1", serial));
    assert(!LeasePolicy::validRequest("attach:abcdef1233456-4789-8abc-0123456789ab:1", serial));

    LeasePolicy leases;
    assert(!leases.acquire(0, user, user, a, a, false, 10));
    assert(!leases.acquire(1, 0, 0, a, a, false, 10));
    assert(!leases.acquire(1, UINT32_MAX, UINT32_MAX, a, a, false, 10));
    assert(!leases.acquire(1, other, user, a, a, false, 10));
    assert(!leases.acquire(1, user, user, a, b, false, 10));
    assert(leases.acquire(1, user, user, a, a, false, 10));
    assert(!leases.acquire(1, user, user, b, b, false, 10));
    assert(!leases.acquire(2, user, user, a, serial, true, 10));
    assert(!leases.acquire(2, user, user, upper, upper, false, 10));
    assert(leases.acquire(2, user, user, b, serial, false, 10));
    assert(!leases.valid(1, user, 9));
    assert(!leases.valid(1, other, 10));
    assert(!leases.renew(1, other, 1000));
    assert(!leases.renew(99, user, 1000));
    assert(leases.renew(2, user, 1500));
    assert(leases.valid(1, user, 2009));
    assert(!leases.valid(1, user, 2010));
    assert(!leases.renew(1, user, 2010));
    assert(!leases.acquire(3, user, user, a, serial, false, 2010));
    leases.release(1);
    leases.release(1);
    assert(leases.valid(2, user, 2010));
    assert(!leases.valid(1, user, 2010));

    // A 5-second input test cannot be prolonged by client heartbeats.
    assert(leases.acquire(3, user, user, a, a, true, 2010));
    for (uint64_t t = 3010; t <= 6010; t += 1000) {
        assert(leases.renew(3, user, t));
        assert(leases.renew(2, user, t));
    }
    assert(leases.valid(3, user, 7009));
    assert(!leases.renew(3, user, 7010));
    assert(leases.valid(2, user, 7010));

    LeasePolicy full;
    for (unsigned i = 1; i <= 8; ++i) {
        const auto device = prefix + std::to_string(i);
        assert(full.acquire(i, user, user, device, device, false, 0));
    }
    const auto ninth = prefix + "9";
    assert(!full.acquire(9, user, user, ninth, ninth, false, 0));
    assert(!full.acquire(9, user, user, ninth, ninth, false, 5000));
    full.release(8);
    assert(full.acquire(9, user, user, ninth, ninth, false, UINT64_MAX - 2000));
    assert(full.valid(9, user, UINT64_MAX - 1));
    assert(!full.renew(9, user, UINT64_MAX));
    std::cout << "Keyboard helper lease checks passed\n";
}
