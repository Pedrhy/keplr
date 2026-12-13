#include "bridge/NativeWindowFx.h"

#include <QAbstractNativeEventFilter>
#include <QCoreApplication>
#include <QGuiApplication>
#include <QHash>
#include <QRect>
#include <QScreen>

#ifdef Q_OS_WIN
#include <dwmapi.h>
#include <windows.h>
#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "user32.lib")

namespace {
enum ACCENT_STATE {
    ACCENT_DISABLED = 0,
    ACCENT_ENABLE_BLURBEHIND = 3,
    ACCENT_ENABLE_ACRYLICBLURBEHIND = 4,
};
struct ACCENT_POLICY {
    int AccentState;
    int AccentFlags;
    DWORD GradientColor;
    int AnimationId;
};
struct WINDOWCOMPOSITIONATTRIBDATA {
    int Attrib;
    PVOID pvData;
    SIZE_T cbData;
};
using fnSetWindowCompositionAttribute = BOOL(WINAPI*)(HWND, WINDOWCOMPOSITIONATTRIBDATA*);

QHash<HWND, QWindow*>& framelessWindows() {
    static QHash<HWND, QWindow*> map;
    return map;
}

struct CachedDwmState {
    bool isFullscreen = false;
    bool glassEnabled = false;
    bool isLight = false;
    DWORD cornerPref = 0;
    DWORD backdrop = 0;
};

QHash<HWND, CachedDwmState>& cachedDwmStates() {
    static QHash<HWND, CachedDwmState> map;
    return map;
}

class FramelessWinEventFilter final : public QAbstractNativeEventFilter {
public:
    bool nativeEventFilter(const QByteArray& eventType, void* message, qintptr* result) override {
        if (eventType != "windows_generic_MSG") return false;
        auto* msg = static_cast<MSG*>(message);
        if (!msg || !msg->hwnd) return false;

        QWindow* win = framelessWindows().value(msg->hwnd, nullptr);
        if (!win) return false;

        const bool isFullscreen = (win->visibility() == QWindow::FullScreen);

        if (msg->message == WM_NCCALCSIZE && msg->wParam == TRUE) {
            // Keep full client area without OS frame; when zoomed, inset by exact DPI-aware frame thickness
            auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(msg->lParam);
            if (IsZoomed(msg->hwnd) && !isFullscreen) {
                const UINT dpi = GetDpiForWindow(msg->hwnd);
                const int fx = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                const int fy = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                params->rgrc[0].left += fx;
                params->rgrc[0].top += fy;
                params->rgrc[0].right -= fx;
                params->rgrc[0].bottom -= fy;
            }
            if (result) *result = 0;
            return true;
        }

        if (msg->message == WM_WINDOWPOSCHANGING && !IsZoomed(msg->hwnd) && win->objectName() != QStringLiteral("pipWindow")) {
            // Keep fullscreen OpenGL HWND 1px taller than rcMonitor off-screen before DWM ever sees monW x monH,
            // so Windows/GPU drivers never engage DXGI DirectFlip / Auto-HDR / Exclusive Fullscreen or flicker on enter/exit.
            auto* wp = reinterpret_cast<WINDOWPOS*>(msg->lParam);
            if (!(wp->flags & SWP_NOSIZE)) {
                HMONITOR hMon = MonitorFromWindow(msg->hwnd, MONITOR_DEFAULTTONEAREST);
                MONITORINFO mi{};
                mi.cbSize = sizeof(mi);
                if (hMon && GetMonitorInfoW(hMon, &mi)) {
                    const int monW = mi.rcMonitor.right - mi.rcMonitor.left;
                    const int monH = mi.rcMonitor.bottom - mi.rcMonitor.top;
                    if (wp->cx == monW && wp->cy == monH) {
                        wp->x = mi.rcMonitor.left;
                        wp->y = mi.rcMonitor.top;
                        wp->cy = monH + 1;
                    }
                }
            }
            return false;
        }

        if (msg->message == WM_GETMINMAXINFO) {
            if (isFullscreen) return false;
            auto* mmi = reinterpret_cast<MINMAXINFO*>(msg->lParam);
            HMONITOR hMon = MonitorFromWindow(msg->hwnd, MONITOR_DEFAULTTONEAREST);
            MONITORINFO mi{};
            mi.cbSize = sizeof(mi);
            if (hMon && GetMonitorInfoW(hMon, &mi)) {
                const UINT dpi = GetDpiForWindow(msg->hwnd);
                const int fx = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                const int fy = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                mmi->ptMaxPosition.x = (mi.rcWork.left - mi.rcMonitor.left) - fx;
                mmi->ptMaxPosition.y = (mi.rcWork.top - mi.rcMonitor.top) - fy;
                mmi->ptMaxSize.x = (mi.rcWork.right - mi.rcWork.left) + fx * 2;
                mmi->ptMaxSize.y = (mi.rcWork.bottom - mi.rcWork.top) + fy * 2;
            }
            if (result) *result = 0;
            return true;
        }

        if (msg->message == WM_SIZE && (msg->wParam == SIZE_MAXIMIZED || msg->wParam == SIZE_RESTORED)) {
            constexpr DWORD kDwmwaWindowCornerPreference = 33;
            DWORD cornerPref = (isFullscreen || IsZoomed(msg->hwnd) || win->visibility() == QWindow::Maximized) ? 1u : 2u;
            DwmSetWindowAttribute(msg->hwnd, kDwmwaWindowCornerPreference, &cornerPref, sizeof(cornerPref));
        }

        if (win->flags().testFlag(Qt::FramelessWindowHint)) {
            if (msg->message == WM_NCACTIVATE) {
                if (result) *result = TRUE;
                return true;
            }
            if (msg->message == WM_NCPAINT) {
                if (result) *result = 0;
                return true;
            }
        }

        return false;
    }
};

void ensureFramelessFilterInstalled(QWindow* win, HWND hwnd, bool enableAeroSnapChrome) {
    static FramelessWinEventFilter* s_filter = nullptr;
    if (!s_filter && QCoreApplication::instance()) {
        s_filter = new FramelessWinEventFilter();
        QCoreApplication::instance()->installNativeEventFilter(s_filter);
    }
    if (!framelessWindows().contains(hwnd)) {
        framelessWindows().insert(hwnd, win);
        QObject::connect(win, &QObject::destroyed, [hwnd]() {
            framelessWindows().remove(hwnd);
            cachedDwmStates().remove(hwnd);
        });
    }
    // Enable Aero Snap / taskbar minimize & restore on main frameless window without WS_CAPTION (preserve setHasBorderInFullScreen during FullScreen)
    if (enableAeroSnapChrome && win->flags().testFlag(Qt::FramelessWindowHint) && win->visibility() != QWindow::FullScreen) {
        LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
        LONG_PTR desired = (style | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU) & ~WS_CAPTION;
        if (style != desired) {
            SetWindowLongPtrW(hwnd, GWL_STYLE, desired);
            SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                         SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE);
        }
    }
}
} // namespace
#endif

namespace keplr {

void NativeWindowFx::applyEffects(QWindow* window, bool glassEnabled, bool isLight, bool alwaysOnTop) {
    if (!window) return;
    setAlwaysOnTop(window, alwaysOnTop);

#ifdef Q_OS_WIN
    HWND hwnd = reinterpret_cast<HWND>(window->winId());
    if (!hwnd) return;

    const bool isFrameless = window->flags().testFlag(Qt::FramelessWindowHint);
    const bool isMainFrameless = isFrameless && window->objectName() != QStringLiteral("pipWindow");
    if (isFrameless) {
        ensureFramelessFilterInstalled(window, hwnd, isMainFrameless && window->flags().testFlag(Qt::WindowMaximizeButtonHint));
    }

    const bool isFullscreen = (window->visibility() == QWindow::FullScreen);
    const bool isMaximized = IsZoomed(hwnd) || (window->visibility() == QWindow::Maximized);
    constexpr DWORD kDwmwaWindowCornerPreference = 33;
    DWORD cornerPref = (isFullscreen || isMaximized) ? 1u : 2u;
    // Keep DWM backdrop constant across Windowed <-> FullScreen transitions so DWM never tears down composition/HDR planes on enter/exit
    DWORD desiredBackdrop = isFrameless ? (glassEnabled ? 3u : 1u) : (glassEnabled ? 3u : 0u);

    auto& cache = cachedDwmStates();
    if (cache.contains(hwnd)) {
        const auto& prev = cache[hwnd];
        if (prev.isFullscreen == isFullscreen
            && prev.glassEnabled == glassEnabled
            && prev.isLight == isLight
            && prev.cornerPref == cornerPref
            && prev.backdrop == desiredBackdrop) {
            return;
        }
    }
    cache[hwnd] = CachedDwmState{ isFullscreen, glassEnabled, isLight, cornerPref, desiredBackdrop };

    BOOL darkMode = isLight ? FALSE : TRUE;
    constexpr DWORD kDwmwaUseImmersiveDarkMode = 20;
    DwmSetWindowAttribute(hwnd, kDwmwaUseImmersiveDarkMode, &darkMode, sizeof(darkMode));

    if (!isFrameless) {
        // Framed dialog windows (e.g. SettingsWindow): keep OS caption opaque while allowing controlled Acrylic in glass mode
        MARGINS margins = glassEnabled ? MARGINS{ -1, -1, -1, -1 } : MARGINS{ 0, 0, 0, 0 };
        DwmExtendFrameIntoClientArea(hwnd, &margins);
        constexpr DWORD kDwmwaSystemBackdropType = 38;
        DwmSetWindowAttribute(hwnd, kDwmwaSystemBackdropType, &desiredBackdrop, sizeof(desiredBackdrop));
        constexpr DWORD kDwmwaCaptionColor = 35;
        DWORD captionColor = isLight ? 0x00FFFFFFu : 0x001C1918u; // opaque #FFFFFF / #18191C (COLORREF 0x00BBGGRR)
        DwmSetWindowAttribute(hwnd, kDwmwaCaptionColor, &captionColor, sizeof(captionColor));
        return;
    }

    // Keep DWM client-area composition active and constant across Windowed/FullScreen so Auto-HDR & DirectFlip do not engage or flicker
    MARGINS margins{ -1, -1, -1, -1 };
    DwmExtendFrameIntoClientArea(hwnd, &margins);

    constexpr DWORD kDwmwaBorderColor = 34;
    DWORD borderNone = 0xFFFFFFFEu; // DWMWA_COLOR_NONE
    DwmSetWindowAttribute(hwnd, kDwmwaBorderColor, &borderNone, sizeof(borderNone));

    constexpr DWORD kDwmwaSystemBackdropType = 38;
    HRESULT hr = DwmSetWindowAttribute(hwnd, kDwmwaSystemBackdropType, &desiredBackdrop, sizeof(desiredBackdrop));

    // Rounded corners ONLY when normal/restored (DWMWCP_ROUND = 2); square when maximized/fullscreen (DWMWCP_DONOTROUND = 1)
    DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &cornerPref, sizeof(cornerPref));

    if (isFullscreen && isMainFrameless) {
        HMONITOR hMon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        MONITORINFO mi{};
        mi.cbSize = sizeof(mi);
        RECT rc{};
        if (hMon && GetMonitorInfoW(hMon, &mi) && GetWindowRect(hwnd, &rc)) {
            const int monW = mi.rcMonitor.right - mi.rcMonitor.left;
            const int monH = mi.rcMonitor.bottom - mi.rcMonitor.top;
            if ((rc.right - rc.left) == monW && (rc.bottom - rc.top) == monH) {
                SetWindowPos(hwnd, nullptr, mi.rcMonitor.left, mi.rcMonitor.top, monW, monH + 1,
                             SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
            }
        }
    }

    if (FAILED(hr)) {
        // Fallback for Windows 10 using SetWindowCompositionAttribute
        static auto setWca = reinterpret_cast<fnSetWindowCompositionAttribute>(
            GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetWindowCompositionAttribute"));
        if (setWca) {
            ACCENT_POLICY policy{};
            policy.AccentState = glassEnabled ? ACCENT_ENABLE_ACRYLICBLURBEHIND : ACCENT_DISABLED;
            policy.AccentFlags = 2;
            policy.GradientColor = isLight ? 0xCCF2F6FC : 0xCC090C14;
            WINDOWCOMPOSITIONATTRIBDATA data{ 19, &policy, sizeof(policy) };
            setWca(hwnd, &data);
        }
    }
#else
    Q_UNUSED(glassEnabled);
    Q_UNUSED(isLight);
#endif
}

void NativeWindowFx::setAlwaysOnTop(QWindow* window, bool onTop) {
    if (!window) return;
#ifdef Q_OS_WIN
    HWND hwnd = reinterpret_cast<HWND>(window->winId());
    if (hwnd) {
        SetWindowPos(hwnd, onTop ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
#else
    if (window->flags().testFlag(Qt::WindowStaysOnTopHint) != onTop) {
        window->setFlag(Qt::WindowStaysOnTopHint, onTop);
    }
#endif
}

void NativeWindowFx::setWindowGeometry(QWindow* window, int x, int y, int width, int height) {
    if (!window) return;
    window->setGeometry(QRect(x, y, qMax(160, width), qMax(90, height)));
}

bool NativeWindowFx::restoreForDrag(QWindow* window, int x, int y, int width, int height) {
    if (!window) return false;
    const int w = qMax(160, width);
    const int h = qMax(90, height);
#ifdef Q_OS_WIN
    HWND hwnd = reinterpret_cast<HWND>(window->winId());
    if (hwnd) {
        if (IsZoomed(hwnd)) {
            ShowWindow(hwnd, SW_SHOWNORMAL);
        }
        SetWindowPos(hwnd, nullptr, x, y, w, h,
                     SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    }
#endif
    if (window->visibility() == QWindow::Maximized) {
        window->showNormal();
    }
    window->setGeometry(QRect(x, y, w, h));
#ifdef Q_OS_WIN
    if (HWND hwnd = reinterpret_cast<HWND>(window->winId())) {
        constexpr DWORD kDwmwaWindowCornerPreference = 33;
        DWORD cornerPref = 2u; // DWMWCP_ROUND
        DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &cornerPref, sizeof(cornerPref));
    }
#endif
    return true;
}

QVariantMap NativeWindowFx::screenAvailableGeometry(QWindow* window) const {
    QScreen* scr = (window && window->screen()) ? window->screen() : QGuiApplication::primaryScreen();
    const QRect r = scr ? scr->availableGeometry() : QRect(0, 0, 1280, 720);
    return {
        {QStringLiteral("x"), r.x()},
        {QStringLiteral("y"), r.y()},
        {QStringLiteral("width"), r.width()},
        {QStringLiteral("height"), r.height()},
    };
}

} // namespace keplr
