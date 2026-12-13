#include "bridge/WindowsAssoc.h"

#include <QCoreApplication>
#include <QDesktopServices>
#include <QDir>
#include <QUrl>

#ifdef Q_OS_WIN
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#endif

namespace keplr {

QStringList WindowsAssoc::supportedExtensions() {
    return {
        QStringLiteral(".mp4"),  QStringLiteral(".mkv"),  QStringLiteral(".webm"),
        QStringLiteral(".avi"),  QStringLiteral(".mov"),  QStringLiteral(".wmv"),
        QStringLiteral(".flv"),  QStringLiteral(".m4v"),  QStringLiteral(".ts"),
        QStringLiteral(".m2ts"), QStringLiteral(".mp3"),  QStringLiteral(".flac"),
        QStringLiteral(".wav"),  QStringLiteral(".ogg"),  QStringLiteral(".opus"),
        QStringLiteral(".aac"),  QStringLiteral(".m4a"),  QStringLiteral(".m3u"),
        QStringLiteral(".m3u8"), QStringLiteral(".pls"),  QStringLiteral(".xspf"),
    };
}

#ifdef Q_OS_WIN
namespace {
bool setHkcuSz(const QString& subKey, const QString& valueName, const QString& data) {
    HKEY hKey = nullptr;
    const std::wstring wKey = subKey.toStdWString();
    LONG rc = RegCreateKeyExW(
        HKEY_CURRENT_USER,
        wKey.c_str(),
        0,
        nullptr,
        REG_OPTION_NON_VOLATILE,
        KEY_SET_VALUE | KEY_CREATE_SUB_KEY,
        nullptr,
        &hKey,
        nullptr
    );
    if (rc != ERROR_SUCCESS || !hKey) {
        return false;
    }
    const std::wstring wName = valueName.toStdWString();
    const std::wstring wData = data.toStdWString();
    const DWORD bytes = static_cast<DWORD>((wData.size() + 1) * sizeof(wchar_t));
    rc = RegSetValueExW(
        hKey,
        valueName.isEmpty() ? nullptr : wName.c_str(),
        0,
        REG_SZ,
        reinterpret_cast<const BYTE*>(wData.c_str()),
        bytes
    );
    RegCloseKey(hKey);
    return rc == ERROR_SUCCESS;
}

bool hkcuValueExists(const QString& subKey, const QString& valueName) {
    HKEY hKey = nullptr;
    const std::wstring wKey = subKey.toStdWString();
    if (RegOpenKeyExW(HKEY_CURRENT_USER, wKey.c_str(), 0, KEY_READ, &hKey) != ERROR_SUCCESS || !hKey) {
        return false;
    }
    const std::wstring wName = valueName.toStdWString();
    DWORD type = 0;
    DWORD cb = 0;
    LONG rc = RegQueryValueExW(
        hKey,
        valueName.isEmpty() ? nullptr : wName.c_str(),
        nullptr,
        &type,
        nullptr,
        &cb
    );
    RegCloseKey(hKey);
    return rc == ERROR_SUCCESS;
}
} // namespace
#endif

QVariantMap WindowsAssoc::registerFileAssociations(const QString& exePathOverride) {
    const QString exePath = QDir::toNativeSeparators(
        exePathOverride.trimmed().isEmpty()
            ? QCoreApplication::applicationFilePath()
            : exePathOverride.trimmed()
    );
    const QStringList exts = supportedExtensions();

#ifdef Q_OS_WIN
    const QString openCmd = QStringLiteral("\"%1\" \"%2\"").arg(exePath, QStringLiteral("%1"));
    const QString iconRef = QStringLiteral("\"%1\",0").arg(exePath);

    bool ok = true;
    // 1. Applications\keplr.exe ("Open with" menu integration)
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Applications\\keplr.exe"), QStringLiteral("FriendlyAppName"), QStringLiteral("Keplr"));
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Applications\\keplr.exe\\DefaultIcon"), QString(), iconRef);
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Applications\\keplr.exe\\shell\\open"), QString(), QStringLiteral("Play with Keplr"));
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Applications\\keplr.exe\\shell\\open\\command"), QString(), openCmd);

    // 2. ProgID Keplr.MediaFile
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Keplr.MediaFile"), QString(), QStringLiteral("Keplr Media File"));
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Keplr.MediaFile\\FriendlyTypeName"), QString(), QStringLiteral("Keplr Media File"));
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Keplr.MediaFile\\DefaultIcon"), QString(), iconRef);
    ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Keplr.MediaFile\\shell\\open\\command"), QString(), openCmd);

    // 3. Capabilities + RegisteredApplications (Windows 10/11 Default Apps Settings integration)
    ok &= setHkcuSz(QStringLiteral("Software\\Keplr\\Capabilities"), QStringLiteral("ApplicationName"), QStringLiteral("Keplr"));
    ok &= setHkcuSz(QStringLiteral("Software\\Keplr\\Capabilities"), QStringLiteral("ApplicationDescription"),
                    QStringLiteral("Modern native desktop media player powered by libmpv and Rust."));
    ok &= setHkcuSz(QStringLiteral("Software\\Keplr\\Capabilities"), QStringLiteral("ApplicationIcon"), iconRef);

    for (const QString& ext : exts) {
        ok &= setHkcuSz(QStringLiteral("Software\\Classes\\Applications\\keplr.exe\\SupportedTypes"), ext, QString());
        ok &= setHkcuSz(QStringLiteral("Software\\Keplr\\Capabilities\\FileAssociations"), ext, QStringLiteral("Keplr.MediaFile"));
    }

    ok &= setHkcuSz(QStringLiteral("Software\\RegisteredApplications"), QStringLiteral("Keplr"), QStringLiteral("Software\\Keplr\\Capabilities"));

    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);

    return {
        {QStringLiteral("ok"), ok},
        {QStringLiteral("count"), exts.size()},
        {QStringLiteral("exePath"), exePath},
        {QStringLiteral("message"), ok
            ? QStringLiteral("Registered %1 media and playlist associations for Keplr.").arg(exts.size())
            : QStringLiteral("Failed to write one or more Windows Registry association keys.")},
    };
#else
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("count"), 0},
        {QStringLiteral("exePath"), exePath},
        {QStringLiteral("message"), QStringLiteral("Windows file association registration is only supported on Windows.")},
    };
#endif
}

bool WindowsAssoc::isFileAssociationsRegistered() {
#ifdef Q_OS_WIN
    return hkcuValueExists(QStringLiteral("Software\\RegisteredApplications"), QStringLiteral("Keplr"))
        && hkcuValueExists(QStringLiteral("Software\\Keplr\\Capabilities\\FileAssociations"), QStringLiteral(".mp4"))
        && hkcuValueExists(QStringLiteral("Software\\Classes\\Applications\\keplr.exe\\shell\\open\\command"), QString());
#else
    return false;
#endif
}

bool WindowsAssoc::openDefaultAppsSettings() {
#ifdef Q_OS_WIN
    const HINSTANCE res = ShellExecuteW(
        nullptr,
        L"open",
        L"ms-settings:defaultapps?registeredAppUser=Keplr",
        nullptr,
        nullptr,
        SW_SHOWNORMAL
    );
    if (reinterpret_cast<INT_PTR>(res) > 32) {
        return true;
    }
#endif
    return QDesktopServices::openUrl(QUrl(QStringLiteral("ms-settings:defaultapps?registeredAppUser=Keplr")));
}

} // namespace keplr
