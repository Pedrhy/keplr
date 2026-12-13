#pragma once

#include <QObject>
#include <QVariantMap>
#include <QWindow>

namespace keplr {

/**
 * @brief Applies native Windows 10/11 composition effects (Liquid Glass / Acrylic backdrop,
 * dark titlebar immersion, and Always-On-Top z-order) with safe fallback on unsupported systems.
 */
class NativeWindowFx : public QObject {
    Q_OBJECT
public:
    explicit NativeWindowFx(QObject* parent = nullptr) : QObject(parent) {}

    Q_INVOKABLE void applyEffects(QWindow* window, bool glassEnabled, bool isLight, bool alwaysOnTop);
    Q_INVOKABLE void setAlwaysOnTop(QWindow* window, bool onTop);
    Q_INVOKABLE void setWindowGeometry(QWindow* window, int x, int y, int width, int height);
    Q_INVOKABLE bool restoreForDrag(QWindow* window, int x, int y, int width, int height);
    Q_INVOKABLE QVariantMap screenAvailableGeometry(QWindow* window) const;
};

} // namespace keplr
