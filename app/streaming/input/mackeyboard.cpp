#include "mackeyboard.h"
#include "mackeyboardidentity.h"

#include <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hid/IOHIDKeys.h>
#include <IOKit/hid/IOHIDLib.h>
#include <IOKit/hid/IOHIDManager.h>
#ifdef MOONLIGHT_HID_DAEMON
#include <IOKit/hidsystem/IOHIDLib.h>
#endif
#include <IOKit/hid/IOHIDUsageTables.h>
#include <sys/sysctl.h>
#include <uuid/uuid.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <mutex>
#include <type_traits>
#include <utility>

namespace MacKeyboard {
namespace {

struct Release {
    void operator()(CFTypeRef object) const { CFRelease(object); }
};

using Handle = std::unique_ptr<std::remove_pointer_t<IOHIDDeviceRef>, Release>;

std::string stringProperty(IOHIDDeviceRef device, CFStringRef key)
{
    auto value = static_cast<CFStringRef>(IOHIDDeviceGetProperty(device, key));
    char text[1024];
    if (value && CFGetTypeID(value) == CFStringGetTypeID() &&
        CFStringGetCString(value, text, sizeof(text), kCFStringEncodingUTF8)) {
        return text;
    }
    return {};
}

uint32_t numberProperty(IOHIDDeviceRef device, CFStringRef key)
{
    auto value = static_cast<CFNumberRef>(IOHIDDeviceGetProperty(device, key));
    int64_t n = 0;
    if (value && CFGetTypeID(value) == CFNumberGetTypeID()) {
        CFNumberGetValue(value, kCFNumberSInt64Type, &n);
    }
    return static_cast<uint32_t>(n);
}

// Treat malformed built-in markers conservatively on both the HID service
// and the USB ancestor. Registry properties may be CFBoolean or CFNumber.
static bool builtIn(CFTypeRef value)
{
    if (!value || value == kCFBooleanFalse) return false;
    int64_t flag = 0;
    return CFGetTypeID(value) != CFNumberGetTypeID() ||
           !CFNumberGetValue(static_cast<CFNumberRef>(value), kCFNumberSInt64Type, &flag) ||
           flag != 0;
}

// A virtual keyboard can report "USB". Require the actual USB ancestor,
// and use its registry ID to group all keyboard interfaces on the board.
uint64_t usbDevice(io_service_t service)
{
    io_registry_entry_t parent = IO_OBJECT_NULL;
    while (IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS) {
        IOObjectRelease(service);
        service = parent;
        if (IOObjectConformsTo(service, "IOUSBHostDevice") ||
            IOObjectConformsTo(service, "IOUSBDevice")) {
            uint64_t id = 0;
            auto internal = IORegistryEntryCreateCFProperty(service, CFSTR("Built-In"), nullptr, 0);
            if (!builtIn(internal)) {
                IORegistryEntryGetRegistryEntryID(service, &id);
            }
            if (internal) {
                CFRelease(internal);
            }
            IOObjectRelease(service);
            return id;
        }
    }
    IOObjectRelease(service);
    return 0;
}

std::string bootScope()
{
    char buffer[64] = {};
    size_t length = sizeof(buffer);
    if (sysctlbyname("kern.bootsessionuuid", buffer, &length, nullptr, 0) != 0 || !buffer[0]) {
        // Without a boot identifier, restrict temporary choices to this process.
        uuid_t id;
        uuid_generate_random(id);
        uuid_unparse_lower(id, buffer);
    }
    return std::string(buffer, strnlen(buffer, sizeof(buffer)));
}

// Do not put raw serial numbers in preferences or diagnostic output.
std::string serialId(IOHIDDeviceRef device, const std::string& serial)
{
    auto vendor = numberProperty(device, CFSTR(kIOHIDVendorIDKey));
    auto product = numberProperty(device, CFSTR(kIOHIDProductIDKey));
    if (!vendor || !product || !Identity::usableSerial(serial)) {
        return {};
    }
    std::string raw = std::to_string(vendor) + ":" + std::to_string(product) + ":" + serial;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(raw.data(), static_cast<CC_LONG>(raw.size()), digest);
    static constexpr char hex[] = "0123456789abcdef";
    std::string result = "usb:";
    for (auto value : digest) {
        result += hex[value >> 4];
        result += hex[value & 15];
    }
    return result;
}

struct Board {
    Device descriptor{};
    std::vector<Handle> interfaces;
};

struct Inventory {
    std::vector<Board> boards;
    std::vector<Identity::Entry> ids;

    Result scan(const std::string& requested, size_t& selected, const std::string& leasedAttachment = {})
    {
        // Enumerate services without opening an IOHIDManager on every keyboard.
        io_iterator_t iter = IO_OBJECT_NULL;
        if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("IOHIDDevice"), &iter)
                != KERN_SUCCESS) {
            return Result::Error;
        }
        std::map<uint64_t, size_t> positions;
        while (io_service_t service = IOIteratorNext(iter)) {
            Handle device(IOHIDDeviceCreate(kCFAllocatorDefault, service));
            if (!device ||
                !IOHIDDeviceConformsTo(device.get(), kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard) ||
                stringProperty(device.get(), CFSTR(kIOHIDTransportKey)) != "USB" ||
                builtIn(IOHIDDeviceGetProperty(device.get(), CFSTR(kIOHIDBuiltInKey)))) {
                IOObjectRelease(service);
                continue;
            }
            const auto usb = usbDevice(service); // consumes service
            if (!usb) {
                continue;
            }
            auto pos = positions.emplace(usb, boards.size());
            auto serial = stringProperty(device.get(), CFSTR(kIOHIDSerialNumberKey));
            const auto stable = serialId(device.get(), serial);
            if (pos.second) {
                static const std::string scope = bootScope();
                const auto token = std::to_string(usb);
                ids.push_back({stable, "attach:" + scope + ":" + token});
                Board board;
                auto& d = board.descriptor;
                d.name = stringProperty(device.get(), CFSTR(kIOHIDProductKey));
                if (d.name.empty()) {
                    d.name = "USB Keyboard";
                }
                char port[32];
                std::snprintf(port, sizeof(port), "USB %08X", numberProperty(device.get(), CFSTR(kIOHIDLocationIDKey)));
                d.detail = std::string(port) + "  #" + token.substr(token.size() > 5 ? token.size() - 5 : 0);
                if (!stable.empty()) {
                    d.detail += "  ID " + stable.substr(4, 6);
                    if (serial.size() >= 8 && serial.find_first_not_of(
                            "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-_") == std::string::npos) {
                        d.detail += "  S/N …" + serial.substr(serial.size() - 4);
                    }
                }
                boards.push_back(std::move(board));
            }
            const auto index = pos.first->second;
            if (stable != ids[index].serialId) {
                // Mixed identity metadata is safe only for the current attachment.
                ids[index].serialId.clear();
            }
            boards[index].interfaces.push_back(std::move(device));
        }
        bool valid = IOIteratorIsValid(iter);
        IOObjectRelease(iter);
        if (!valid) {
            boards.clear();
            return Result::Error;
        }
        static Identity::History history;
        static std::mutex mutex;
        std::lock_guard<std::mutex> lock(mutex);
        history.observe(ids);
#if defined(MOONLIGHT_KEYBOARD_PORTABLE) && !defined(MOONLIGHT_HID_DAEMON)
        Identity::syncDuplicateHistory(history, ids);
#elif !defined(MOONLIGHT_HID_DAEMON) && !defined(MOONLIGHT_HID_ENUMERATION_TEST)
        // Remember serial collisions across processes and restarts. Only
        // identifiers of duplicate external keyboards are recorded.
        bool dirty = false;
        for (const auto& entry : ids) {
            if (entry.serialId.empty()) {
                continue;
            }
            const std::string key = "KeyboardDuplicate-" + entry.serialId;
            auto name = CFStringCreateWithCString(nullptr, key.c_str(), kCFStringEncodingASCII);
            if (!name) {
                history.markAmbiguous(entry.serialId);
                continue;
            }
            if (CFPreferencesGetAppBooleanValue(name, kCFPreferencesCurrentApplication, nullptr)) {
                history.markAmbiguous(entry.serialId);
            }
            else if (history.preferred(entry) == entry.attachmentId) {
                CFPreferencesSetAppValue(name, kCFBooleanTrue, kCFPreferencesCurrentApplication);
                dirty = true;
            }
            CFRelease(name);
        }
        if (dirty) {
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
        }
#endif
        for (size_t i = 0; i < boards.size(); ++i) {
            auto& d = boards[i].descriptor;
            d.attachmentId = ids[i].attachmentId;
            d.id = history.preferred(ids[i]);
            d.persistent = persistentId(d.id);
        }
        return history.select(ids, requested, selected, leasedAttachment);
    }
};

} // namespace

bool hasPermission()
{
    if (__builtin_available(macOS 10.15, *)) {
#ifdef MOONLIGHT_HID_DAEMON
        // A launch daemon has no GUI session. Check its own HID authorization,
        // in addition to the app's independent Input Monitoring permission.
        return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted;
#else
        return CGPreflightListenEventAccess();
#endif
    }
    return true;
}

Result resolve(const std::string& id, std::string& attachment)
{
    attachment.clear();
    Inventory inventory;
    size_t index = 0;
    const auto result = inventory.scan(id, index);
    if (result == Result::Active) {
        attachment = inventory.boards[index].descriptor.attachmentId;
    }
    return result;
}

std::vector<Device> devices()
{
    Inventory inventory;
    size_t unused = 0;
    inventory.scan({}, unused);
    std::vector<Device> list;
    for (auto& board : inventory.boards) {
        list.push_back(std::move(board.descriptor));
    }
    return list;
}

#ifndef MOONLIGHT_HID_DAEMON
bool requestPermission()
{
    if (__builtin_available(macOS 10.15, *)) {
        if (!hasPermission()) {
            CGRequestListenEventAccess();
        }
    }
    return hasPermission();
}
#endif

struct Capture::State {
    std::vector<Handle> interfaces;
    std::function<void(unsigned, bool)> callback;
    CFRunLoopRef loop = CFRunLoopGetCurrent();
    CFStringRef mode = CFStringCreateWithFormat(nullptr, nullptr, CFSTR("Moonlight.HID.%p"),
                                                static_cast<void*>(this));
    bool active = false;
    Result failure = Result::Error;

    ~State()
    {
        active = false;
        for (const auto& hid : interfaces) {
            IOHIDDeviceUnscheduleFromRunLoop(hid.get(), loop, mode);
            IOHIDDeviceClose(hid.get(), kIOHIDOptionsTypeNone);
        }
        if (mode) {
            CFRelease(mode);
        }
    }

    static void removed(void* context, IOReturn, void*)
    {
        auto& state = *static_cast<State*>(context);
        if (state.active) {
            state.failure = Result::Missing;
            state.active = false;
        }
    }

    static void changed(void* context, IOReturn status, void*, IOHIDValueRef value)
    {
        auto& state = *static_cast<State*>(context);
        if (status != kIOReturnSuccess || !value) {
            state.active = false;
            return;
        }
        IOHIDElementRef element = IOHIDValueGetElement(value);
        if (!state.active || !element ||
            IOHIDElementGetUsagePage(element) != kHIDPage_KeyboardOrKeypad) {
            return;
        }
        const auto usage = IOHIDElementGetUsage(element);
        if (!usage || usage > 0xe7 || IOHIDValueGetLength(value) > static_cast<CFIndex>(sizeof(CFIndex))) {
            return;
        }
        const bool down = IOHIDValueGetIntegerValue(value) != 0;
        if (usage <= 3) {
            // HID rollover and error indications can invalidate held-key state.
            if (down) {
                state.active = false;
            }
            return;
        }
        state.callback(usage, down);
    }
};

Capture::Capture() = default;
Capture::~Capture() = default;

Result Capture::open(const std::string& id, std::function<void(unsigned, bool)> callback,
                     const std::string& leasedAttachment)
{
    close();
    if (id.empty() || !callback || (persistentId(id) && leasedAttachment.empty())) {
        return Result::Error;
    }
    if (!hasPermission()) {
        return Result::Permission;
    }
    Inventory inventory;
    size_t index = 0;
    const auto status = inventory.scan(id, index, leasedAttachment);
    if (status != Result::Active) {
        return status;
    }

    auto state = std::make_shared<State>();
    if (!state->mode) {
        return Result::Error;
    }
    state->callback = std::move(callback);
    auto& targets = inventory.boards[index].interfaces;
    state->interfaces.reserve(targets.size());
    for (auto& hid : targets) {
        // Any failure unwinds previously seized interfaces before returning.
        const auto result = IOHIDDeviceOpen(hid.get(), kIOHIDOptionsTypeSeizeDevice);
        if (result != kIOReturnSuccess) {
            if (result == kIOReturnExclusiveAccess || result == kIOReturnBusy) {
                return Result::Busy;
            }
            if (result == kIOReturnNotPrivileged) {
                return Result::Privilege;
            }
            if (result == kIOReturnNotPermitted) {
                return Result::Permission;
            }
            return result == kIOReturnNoDevice ? Result::Missing : Result::Error;
        }
        IOHIDDeviceRegisterRemovalCallback(hid.get(), State::removed, state.get());
        IOHIDDeviceRegisterInputValueCallback(hid.get(), State::changed, state.get());
        IOHIDDeviceScheduleWithRunLoop(hid.get(), state->loop, state->mode);
        state->interfaces.push_back(std::move(hid));
    }
    state->active = true;
    m_State = std::move(state);
    return Result::Active;
}

Result Capture::pump()
{
    // A callback can request a close. Keep the callback context alive until
    // the current run loop pass returns, and stop dispatching immediately.
    const auto state = m_State;
    if (!state || state->loop != CFRunLoopGetCurrent()) {
        return Result::Error;
    }
    // A bounded, non-blocking drain on a private mode keeps SDL responsive.
    for (int n = 0; n < 8 && state->active; ++n) {
        auto result = CFRunLoopRunInMode(state->mode, 0, true);
        if (result == kCFRunLoopRunFinished) {
            state->active = false;
        }
        if (result != kCFRunLoopRunHandledSource) {
            break;
        }
    }
    return state->active ? Result::Active : state->failure;
}

void Capture::close()
{
    if (m_State) {
        m_State->active = false;
        m_State.reset();
    }
}

} // namespace MacKeyboard
