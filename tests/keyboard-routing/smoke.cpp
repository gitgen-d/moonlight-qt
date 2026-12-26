#include "../../app/streaming/input/mackeyboard.h"

#include <cstdlib>
#include <iostream>
#include <set>
#include <string>

// Only enumerate device metadata. Do not open, claim, or log any keyboard.
int main()
{
    using namespace MacKeyboard;
    Capture unopened;
    std::string attachment = "old";
    if (unopened.pump() != Result::Error ||
        resolve("invalid", attachment) != Result::Missing || !attachment.empty()) {
        std::cerr << "Unexpected status for an inactive keyboard\n";
        return EXIT_FAILURE;
    }
    std::set<std::string> ids;
    for (const auto& device : MacKeyboard::devices()) {
        if (device.id.empty() || !ids.insert(device.id).second) {
            std::cerr << "Missing or duplicate selectable keyboard ID\n";
            return EXIT_FAILURE;
        }
    }
    // A headless CI runner may have no physical keyboards.
    std::cout << "Keyboard enumeration smoke check passed\n";
}
