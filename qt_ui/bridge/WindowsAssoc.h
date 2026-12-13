#pragma once

#include <QString>
#include <QStringList>
#include <QVariantMap>

namespace keplr {

/**
 * @brief Registers Windows 10/11 HKCU file associations, "Open with" metadata,
 *        Capabilities, and RegisteredApplications entries for Keplr, and opens
 *        Windows Default Apps settings directly for user selection.
 */
class WindowsAssoc {
public:
    static QStringList supportedExtensions();
    static QVariantMap registerFileAssociations(const QString& exePathOverride = QString());
    static bool isFileAssociationsRegistered();
    static bool openDefaultAppsSettings();
};

} // namespace keplr
