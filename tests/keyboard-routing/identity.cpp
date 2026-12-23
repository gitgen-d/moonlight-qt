#include "../../app/streaming/input/mackeyboardidentity.h"

#include <algorithm>
#include <cassert>

int main()
{
    using namespace MacKeyboard;
    using Identity::Entry;

    const std::string a = "usb:" + std::string(64, 'a');
    const std::string b = "usb:" + std::string(64, 'b');
    assert(persistentId(a));
    assert(!persistentId("usb:"));
    assert(!persistentId("usb:" + std::string(64, 'x')));
    assert(!persistentId("attach:boot:1"));
    assert(!Identity::usableSerial("00000000"));
    assert(!Identity::usableSerial("ffFFffFF"));
    assert(!Identity::usableSerial(""));
    assert(Identity::usableSerial("01230F"));

    Identity::History ids;
    std::vector<Entry> boards{{a, "attach:boot:1"}, {b, "attach:boot:2"}};
    ids.observe(boards);
    std::size_t index = 0;
    assert(ids.select(boards, b, index) == Result::Active && index == 1);
    std::reverse(boards.begin(), boards.end());
    assert(ids.select(boards, b, index) == Result::Active && index == 0);
    assert(ids.select(boards, "", index) == Result::Missing);
    assert(ids.select(boards, b, index, "attach:boot:2") == Result::Active);
    assert(ids.select(boards, b, index, "attach:boot:1") == Result::Missing);
    assert(ids.select({{b, "attach:boot:7"}}, b, index, "attach:boot:2") == Result::Missing);

    // Two boards report the same non-empty serial. The ambiguous serial
    // must stay blocked even when only the second board is still connected.
    boards[0].serialId = a;
    ids.observe(boards);
    assert(ids.select(boards, a, index) == Result::Ambiguous);
    // A second board was plugged in after the first scan but before the open.
    assert(ids.select(boards, a, index, "attach:boot:1") == Result::Ambiguous);
    assert(ids.preferred(boards[0]) == "attach:boot:2");
    assert(ids.select(boards, "attach:boot:1", index) == Result::Active && index == 1);
    Identity::History later;
    later.markAmbiguous(a);
    assert(later.select({boards[0]}, a, index) == Result::Ambiguous);
    assert(later.select({boards[0]}, "attach:boot:2", index) == Result::Active);
    boards.pop_back();
    ids.observe(boards);
    assert(ids.select(boards, a, index) == Result::Ambiguous);
    assert(ids.select(boards, "attach:boot:1", index) == Result::Missing);

    boards = {{"", "attach:boot:3"}, {"", "attach:boot:4"}};
    ids.observe(boards);
    assert(ids.select(boards, "attach:boot:4", index) == Result::Active && index == 1);
    boards[1].attachmentId = "attach:boot:5";
    assert(ids.select(boards, "attach:boot:4", index) == Result::Missing);
    assert(ids.select(boards, "attach:otherboot:5", index) == Result::Missing);
    assert(ids.select(boards, b, index) == Result::Missing);
}
