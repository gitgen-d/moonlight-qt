#include "../../app/streaming/input/keyboardbinding.h"
#include "../../app/streaming/input/mackeyboard.h"

#include <QCoreApplication>
#include <QProcess>
#include <QSettings>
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
    QCoreApplication::setOrganizationName("MoonlightTests");
    QCoreApplication::setApplicationName("KeyboardRouting");

    const QString a = "usb:" + QString(64, 'a');
    const QString b = "usb:" + QString(64, 'b');
    if (argc == 2) {
        Lease first(a);
        Lease second(b);
        if (QString::fromUtf8(argv[1]) == "crash") {
            std::_Exit(first.acquired() ? 0 : 1);
        }
        expect(!first.acquired() && second.acquired(), "one holder per device");
        expect(loadBinding("host/a").id == a, "shared settings visible in second process");
        expect(saveBinding("host/b", {Binding::Dedicated, b, "Board B", false}), "write from second process");
        return 0;
    }

    auto child = [](const QString& mode) {
        QProcess process;
        process.start(QCoreApplication::applicationFilePath(), QStringList{mode});
        expect(process.waitForFinished(10000) && process.exitStatus() == QProcess::NormalExit &&
               process.exitCode() == 0, "child process");
    };
    expect(loadBinding("host/a").mode == Binding::Standard, "unchanged default");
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

    QSettings settings;
    settings.setValue("KeyboardBindings/v1/626164", "broken");
    settings.sync();
    expect(loadBinding("bad").mode == Binding::Disabled, "corrupted preference fails closed");
    settings.setValue("KeyboardBindings/v1/626164", QVariantMap{
        {"mode", "dedicated"}, {"id", a}, {"reconnect", true}
    });
    settings.sync();
    expect(loadBinding("bad").mode == Binding::Disabled, "legacy serial requires explicit approval");
    expect(!saveBinding("host/a", {Binding::Dedicated, "usb:bad", {}, true}), "reject malformed ID");
    std::cout << "Settings and cross-process keyboard lease checks passed\n";
}
