#include "../../app/streaming/input/keyboardbinding.h"
#include "../../app/streaming/input/mackeyboard.h"
#include "../../app/streaming/input/mackeyboardidentity.h"

#include <QCoreApplication>
#include <QFile>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <cstdlib>
#include <iostream>

using namespace MacKeyboard;

static void expect(bool ok, const char* description)
{
    if (!ok) {
        std::cerr << "FAIL: " << description << '\n';
        std::exit(EXIT_FAILURE);
    }
}

int main(int argc, char** argv)
{
    // The child inherits a private settings and lock directory from the parent.
    QTemporaryDir tmp;
    if (argc == 1) {
        expect(tmp.isValid(), "test directory");
        qputenv("XDG_CONFIG_HOME", tmp.path().toUtf8());
        qputenv("XDG_DATA_HOME", tmp.path().toUtf8());
    }
    QCoreApplication app(argc, argv);
    QStandardPaths::setTestModeEnabled(true);
    QCoreApplication::setOrganizationName("MoonlightTests");
    QCoreApplication::setApplicationName("KeyboardRouting");
    QSettings::setDefaultFormat(QSettings::IniFormat);
    for (const auto scope : {QSettings::UserScope, QSettings::SystemScope}) {
        QSettings::setPath(QSettings::IniFormat, scope, qEnvironmentVariable("XDG_CONFIG_HOME"));
    }

    const QString a = "usb:" + QString(64, 'a');
    const QString b = "usb:" + QString(64, 'b');
#ifdef MOONLIGHT_KEYBOARD_PORTABLE
    if (argc == 2 && QString::fromUtf8(argv[1]).startsWith("duplicate-")) {
        const auto id = QString::fromUtf8(argv[1]).endsWith('a') ? a.toStdString() : b.toStdString();
        Identity::History childHistory;
        std::vector<Identity::Entry> pair{{id, "attach:one"}, {id, "attach:two"}};
        childHistory.observe(pair);
        Identity::syncDuplicateHistory(childHistory, pair);
        expect(childHistory.preferred(pair[0]) == "attach:one" &&
               childHistory.preferred(pair[1]) == "attach:two", "separate equal serials");
        return 0;
    }
#endif
    if (argc == 2) {
        Lease first(a);
        Lease second(b);
        if (QString::fromUtf8(argv[1]) == "crash") {
            std::_Exit(first.acquired() ? 0 : 1);
        }
        expect(!first.acquired() && second.acquired(), "one holder per device");
        const auto saved = loadBinding("host/a");
        expect(saved.id == a && saved.reconnect, "typed opt-ins visible in second process");
        expect(saveBinding("host/b", {Binding::Dedicated, b, "Board B", false}), "write from second process");
        return 0;
    }

    auto child = [](const QString& mode) {
        QProcess process;
        process.start(QCoreApplication::applicationFilePath(), QStringList{mode});
        expect(process.waitForFinished(10000) && process.exitStatus() == QProcess::NormalExit &&
               process.exitCode() == 0, "child process");
    };
    QSettings settings;
    settings.setValue("test", true);
    settings.sync();
    expect(loadBinding("host/a").mode == Binding::Standard, "unchanged default");
#ifdef MOONLIGHT_KEYBOARD_PORTABLE
    expect(loadBinding({}).mode == Binding::Disabled, "no system input without a host identity");
#endif
    expect(!saveBinding("", {}), "no empty host");
    expect(!saveBinding("host/a", {Binding::Dedicated, {}, {}, true}), "no empty ID");
    expect(saveBinding("host/a", {Binding::Dedicated, a, " Board A ", true}), "save A");
    expect(loadBinding("host/a").alias == "Board A" && loadBinding("host/a").reconnect, "alias and reconnect");
    expect(loadBinding("host/A").mode == Binding::Standard, "case independent encoding");

    {
        Lease held(a);
        expect(held.acquired() && inUse(a) && !inUse(b), "initial lease");
        child("check");
        expect(loadBinding("host/b").id == b && loadBinding("host/a").id == a, "host isolation");
    }
    expect(!inUse(a), "normal release");
    child("crash");
    expect(!inUse(a), "stale lock detection");
    Lease reclaimed(a);
    expect(reclaimed.acquired(), "recover lease after process exit");

    expect(saveBinding("host/a", {Binding::Dedicated, "attach:current:1", "temp", true}), "temporary");
    expect(!loadBinding("host/a").reconnect, "no resume for temporary ID");
    expect(saveBinding("host/a", {Binding::Disabled, {}, {}, false}), "turn off");
    expect(loadBinding("host/a").mode == Binding::Disabled, "off survives restart");
    expect(saveBinding("host/a", {}), "clear");
    expect(loadBinding("host/a").mode == Binding::Standard, "restore standard");

    settings.setValue("KeyboardBindings/v1/626164", "broken");
    settings.sync();
    expect(loadBinding("bad").mode == Binding::Disabled, "corrupted preference fails closed");
    settings.setValue("KeyboardBindings/v1/626164", QVariant{});
    settings.sync();
    expect(settings.contains("KeyboardBindings/v1/626164") &&
           loadBinding("bad").mode == Binding::Disabled, "explicit invalid value is not an absent key");
    QVariantMap flags{{"mode", "dedicated"}, {"id", a}, {"remember", "invalid"}, {"reconnect", true}};
    settings.setValue("KeyboardBindings/v1/626164", flags);
    settings.sync();
    expect(loadBinding("bad").mode == Binding::Disabled, "only boolean opt-in can authorize a serial");
    flags["remember"] = true;
    flags["reconnect"] = "invalid";
    settings.setValue("KeyboardBindings/v1/626164", flags);
    settings.sync();
    expect(loadBinding("bad").mode == Binding::Dedicated && !loadBinding("bad").reconnect,
           "a corrupt reconnect flag cannot authorize a retry");
    settings.setValue("KeyboardBindings/v1/626164", QVariantMap{
        {"mode", "dedicated"}, {"id", a}, {"reconnect", true}
    });
    settings.sync();
    expect(loadBinding("bad").mode == Binding::Disabled, "legacy serial requires explicit approval");
    expect(!saveBinding("host/a", {Binding::Dedicated, "usb:bad", {}, true}), "reject malformed ID");
#ifdef MOONLIGHT_KEYBOARD_PORTABLE
    const auto unique = "usb:" + std::string(64, 'c');
    std::vector<Identity::Entry> boards{{a.toStdString(), "attach:new-a"}, {b.toStdString(), "attach:new-b"},
                                        {unique, "attach:other"}};
    Identity::History history;
    history.observe(boards);
    Identity::syncDuplicateHistory(history, boards);
    expect(history.preferred(boards[0]) == a.toStdString(), "initially unique");
    QProcess first, second;
    first.start(QCoreApplication::applicationFilePath(), {"duplicate-a"});
    second.start(QCoreApplication::applicationFilePath(), {"duplicate-b"});
    for (auto* process : {&first, &second}) {
        expect(process->waitForFinished(10000) && process->exitStatus() == QProcess::NormalExit &&
               process->exitCode() == 0, "parallel collision writers");
    }
    Identity::syncDuplicateHistory(history, boards);
    std::size_t selected = 0;
    expect(history.select(boards, a.toStdString(), selected) == Result::Ambiguous &&
           history.select(boards, b.toStdString(), selected) == Result::Ambiguous, "both markers survive");
    expect(history.preferred(boards[2]) == unique, "no false conflict");
    expect(history.select(boards, "attach:new-b", selected) == Result::Active && selected == 1,
           "manual attachment still works");
    expect(loadBinding("host/b").id == b, "host record preserved");
    auto unavailable = [&] {
        expect(loadBinding("host/b").mode == Binding::Disabled, "no implicit system keyboard");
        expect(!saveBinding("host/b", {}), "do not write outside a usable profile");
        auto current = boards;
        Identity::History fresh;
        Identity::syncDuplicateHistory(fresh, current);
        expect(fresh.select(current, unique, selected) != Result::Active &&
               fresh.select(current, "attach:other", selected) == Result::Active,
               "profile error allows temporary selection only");
    };
    expect(QFile::setPermissions(settings.fileName(), QFileDevice::ReadOwner), "simulate read-only profile");
    unavailable();
    expect(QFile::setPermissions(settings.fileName(), QFileDevice::ReadOwner | QFileDevice::WriteOwner),
           "restore fixture permissions");
    expect(QFile::rename(settings.fileName(), settings.fileName() + ".old"), "simulate missing profile");
    unavailable();
    QSettings::setDefaultFormat(QSettings::NativeFormat);
    unavailable();
#endif
    std::cout << "Settings and cross-process keyboard lease checks passed\n";
}
