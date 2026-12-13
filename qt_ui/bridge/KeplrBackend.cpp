#include "bridge/KeplrBackend.h"
#include "bridge/WindowsAssoc.h"
#include "keplr_core.h"

#include <QClipboard>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJSValue>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeySequence>
#include <QMetaObject>
#include <QRandomGenerator>
#include <QUrl>

namespace keplr {

KeplrBackend::KeplrBackend(QObject* parent) : QObject(parent) {
    m_toastTimer.setSingleShot(true);
    m_toastTimer.setInterval(2400);
    connect(&m_toastTimer, &QTimer::timeout, this, [this]() {
        m_osdToast.clear();
        emit osdToastChanged();
    });
}

KeplrBackend::~KeplrBackend() {
    shutdown();
}

bool KeplrBackend::initialize() {
    if (m_core) return true;
    m_core = keplr_core_create();
    if (!m_core) return false;

    keplr_core_set_event_callback(m_core, &KeplrBackend::onRustEvent, this);

    m_playback = invoke(QStringLiteral("playback.state")).toMap();
    m_stats = invoke(QStringLiteral("playback.stats")).toMap();
    m_settings = invoke(QStringLiteral("settings.getAll")).toMap();
    refreshThemesAndLayouts();
    refreshShortcuts();
    refreshPlugins();

    const QString rep = m_settings.value(QStringLiteral("playlist.repeatMode"), QStringLiteral("off")).toString();
    m_repeatMode = (rep == QStringLiteral("all") || rep == QStringLiteral("one")) ? rep : QStringLiteral("off");
    m_shuffle = m_settings.value(QStringLiteral("playlist.shuffle"), false).toBool();

    emit playbackChanged();
    emit statsChanged();
    emit settingsChanged();
    emit repeatModeChanged();
    emit shuffleChanged();
    return true;
}

void KeplrBackend::shutdown() {
    if (m_core) {
        keplr_core_set_event_callback(m_core, nullptr, nullptr);
        keplr_core_destroy(m_core);
        m_core = nullptr;
    }
}

void* KeplrBackend::rawMpvHandle() const {
    return m_core ? keplr_core_mpv_handle(m_core) : nullptr;
}

void KeplrBackend::onRustEvent(const char* eventName, const char* payloadJson, void* userData) {
    auto* self = static_cast<KeplrBackend*>(userData);
    if (!self) return;
    const QString ev = QString::fromUtf8(eventName);
    const QString pay = QString::fromUtf8(payloadJson);
    QMetaObject::invokeMethod(self, [self, ev, pay]() {
        self->handleEventOnMainThread(ev, pay);
    }, Qt::QueuedConnection);
}

void KeplrBackend::handleEventOnMainThread(const QString& eventName, const QString& payloadJson) {
    const QJsonDocument doc = QJsonDocument::fromJson(payloadJson.toUtf8());
    const QVariant parsed = doc.toVariant();

    if (eventName == QStringLiteral("playback://state")) {
        m_playback = parsed.toMap();
        emit playbackChanged();
    } else if (eventName == QStringLiteral("playback://stats")) {
        m_stats = parsed.toMap();
        emit statsChanged();
    } else if (eventName == QStringLiteral("audio://spectrum")) {
        m_spectrum = parsed.toMap();
        emit spectrumChanged();
    } else if (eventName == QStringLiteral("recording://jobs")) {
        m_recordingJobs = parsed.toList();
        emit recordingJobsChanged();
    } else if (eventName == QStringLiteral("playlist://import-progress")) {
        m_importProgress = parsed.toMap();
        emit importProgressChanged();
        if (m_importProgress.value(QStringLiteral("status")).toString() == QStringLiteral("completed")) {
            showToast(QStringLiteral("Imported %1 playlist items")
                .arg(m_importProgress.value(QStringLiteral("importedCount")).toInt()));
        }
    } else if (eventName == QStringLiteral("library://scan-progress")) {
        m_libraryProgress = parsed.toMap();
        emit libraryProgressChanged();
    } else if (eventName == QStringLiteral("playback://error")) {
        const QString msg = parsed.toString();
        showToast(msg);
        emit errorOccurred(msg);
    } else if (eventName == QStringLiteral("playback://eof")) {
        handleEndOfFile();
    } else if (eventName == QStringLiteral("plugin://httpResponse")) {
        const QVariantMap map = parsed.toMap();
        emit pluginHttpResponse(
            map.value(QStringLiteral("pluginId")).toString(),
            map.value(QStringLiteral("requestId")).toString(),
            map);
    }
}

void KeplrBackend::handleEndOfFile() {
    if (m_repeatMode == QStringLiteral("one")) {
        seekAbsolute(0.0);
        play();
        return;
    }

    if (m_queueTotal > 0 && m_queueIndex >= 0) {
        if (m_shuffle && m_queueTotal > 1) {
            const int next = QRandomGenerator::global()->bounded(m_queueTotal);
            playQueueAt(next);
            return;
        }
        const int next = m_queueIndex + 1;
        if (next < m_queueTotal) {
            playQueueAt(next);
            return;
        }
        if (m_repeatMode == QStringLiteral("all")) {
            playQueueAt(0);
            return;
        }
    } else if (m_repeatMode == QStringLiteral("all") && m_playback.value(QStringLiteral("hasMedia")).toBool()) {
        seekAbsolute(0.0);
        play();
        return;
    }

    // Repeat Off after final item -> remain paused cleanly at end or reset
    pause();
}

void KeplrBackend::playQueueAt(int index) {
    if (index < 0) return;
    if (!m_adHocQueue.isEmpty()) {
        if (index >= m_adHocQueue.size()) return;
        const QVariantMap item = m_adHocQueue.at(index).toMap();
        m_queueIndex = index;
        m_queueTotal = m_adHocQueue.size();
        emit queueChanged();
        emit customQueueItemActivated(item);
        const QString qUrl = urlToLocalPath(item.value(QStringLiteral("url")).toString());
        keplr_core_load_file(m_core,
                             qUrl.toUtf8().constData(),
                             item.value(QStringLiteral("title")).toString().toUtf8().constData(),
                             item.value(QStringLiteral("startAtSec"), 0.0).toDouble());
        return;
    }
    QVariantMap q;
    if (m_queuePlaylistId > 0) q[QStringLiteral("playlistId")] = m_queuePlaylistId;
    q[QStringLiteral("search")] = m_queueSearch;
    q[QStringLiteral("group")] = m_queueGroup;
    q[QStringLiteral("favoritesOnly")] = m_queueFavOnly;
    q[QStringLiteral("recentOnly")] = m_queueRecentOnly;
    q[QStringLiteral("sortBy")] = m_queueSortBy;
    q[QStringLiteral("offset")] = index;
    q[QStringLiteral("limit")] = 1;

    const QVariantMap res = invoke(QStringLiteral("playlist.queryPage"), {{QStringLiteral("query"), q}}).toMap();
    m_queueTotal = res.value(QStringLiteral("total")).toInt();
    const QVariantList items = res.value(QStringLiteral("items")).toList();
    if (!items.isEmpty()) {
        const QVariantMap item = items.first().toMap();
        m_queueIndex = index;
        emit queueChanged();
        loadFile(item.value(QStringLiteral("url")).toString(), item.value(QStringLiteral("title")).toString(), 0.0);
        invoke(QStringLiteral("playlist.markPlayed"), {{QStringLiteral("itemId"), item.value(QStringLiteral("id"))}});
    }
}

void KeplrBackend::setActiveQueue(int playlistId, const QString& search, const QString& group,
                                 bool favoritesOnly, bool recentOnly, const QString& sortBy, int currentIndex) {
    m_adHocQueue.clear();
    m_queuePlaylistId = playlistId;
    m_queueSearch = search;
    m_queueGroup = group;
    m_queueFavOnly = favoritesOnly;
    m_queueRecentOnly = recentOnly;
    m_queueSortBy = sortBy;
    m_queueIndex = currentIndex;

    QVariantMap q;
    if (m_queuePlaylistId > 0) q[QStringLiteral("playlistId")] = m_queuePlaylistId;
    q[QStringLiteral("search")] = m_queueSearch;
    q[QStringLiteral("group")] = m_queueGroup;
    q[QStringLiteral("favoritesOnly")] = m_queueFavOnly;
    q[QStringLiteral("recentOnly")] = m_queueRecentOnly;
    q[QStringLiteral("sortBy")] = m_queueSortBy;
    q[QStringLiteral("offset")] = 0;
    q[QStringLiteral("limit")] = 1;
    const QVariantMap res = invoke(QStringLiteral("playlist.queryPage"), {{QStringLiteral("query"), q}}).toMap();
    m_queueTotal = res.value(QStringLiteral("total")).toInt();
    emit queueChanged();
}

void KeplrBackend::setCustomQueue(const QVariantList& entries, int currentIndex) {
    m_adHocQueue = entries;
    m_queuePlaylistId = -1;
    m_queueTotal = entries.size();
    m_queueIndex = qBound(-1, currentIndex, entries.size() - 1);
    emit queueChanged();
}

void KeplrBackend::playNext() {
    if (m_queueTotal <= 0) return;
    if (m_shuffle && m_queueTotal > 1) {
        playQueueAt(QRandomGenerator::global()->bounded(m_queueTotal));
        return;
    }
    int next = m_queueIndex + 1;
    if (next >= m_queueTotal) {
        if (m_repeatMode == QStringLiteral("all")) next = 0;
        else return;
    }
    playQueueAt(next);
}

void KeplrBackend::playPrevious() {
    if (m_queueTotal <= 0) return;
    int prev = m_queueIndex - 1;
    if (prev < 0) {
        prev = (m_repeatMode == QStringLiteral("all")) ? (m_queueTotal - 1) : 0;
    }
    playQueueAt(prev);
}

QString KeplrBackend::urlToLocalPath(const QString& urlOrPath) const {
    const QString trimmed = urlOrPath.trimmed();
    if (trimmed.isEmpty()) return {};
    if (trimmed.startsWith(QStringLiteral("file:"), Qt::CaseInsensitive)) {
        const QUrl u(trimmed);
        const QString local = u.toLocalFile();
        if (!local.isEmpty()) return local;
    }
    if (!trimmed.contains(QStringLiteral("://")) && trimmed.contains(QLatin1Char('%'))) {
        const QString decoded = QUrl::fromPercentEncoding(trimmed.toUtf8());
        if (!decoded.isEmpty()) return decoded;
    }
    return trimmed;
}

void KeplrBackend::loadFile(const QString& pathOrUrl, const QString& titleOverride, double startAtSec) {
    if (!m_core) return;
    if (!m_activeMediaPluginId.isEmpty()) {
        m_activeMediaPluginId.clear();
        m_activeMediaPluginName.clear();
        emit activeMediaPluginChanged();
    }
    const QString normalized = urlToLocalPath(pathOrUrl);
    keplr_core_load_file(m_core, normalized.toUtf8().constData(), titleOverride.toUtf8().constData(), startAtSec);
}

void KeplrBackend::togglePause() { if (m_core) keplr_core_toggle_pause(m_core); }
void KeplrBackend::play() { if (m_core) keplr_core_play(m_core); }
void KeplrBackend::pause() { if (m_core) keplr_core_pause(m_core); }
void KeplrBackend::stop() {
    if (m_core) keplr_core_stop(m_core);
    if (!m_activeMediaPluginId.isEmpty()) {
        m_activeMediaPluginId.clear();
        m_activeMediaPluginName.clear();
        emit activeMediaPluginChanged();
    }
}
void KeplrBackend::seekAbsolute(double seconds) { if (m_core) keplr_core_seek_abs(m_core, seconds); }
void KeplrBackend::seekRelative(double delta) { if (m_core) keplr_core_seek_rel(m_core, delta); }
void KeplrBackend::setVolume(int vol) { if (m_core) keplr_core_set_volume(m_core, vol); }
void KeplrBackend::toggleMute() { if (m_core) keplr_core_toggle_mute(m_core); }

static QVariant normalizeJsVariant(const QVariant& v) {
    if (v.userType() == qMetaTypeId<QJSValue>()) {
        return normalizeJsVariant(v.value<QJSValue>().toVariant());
    }
    if (v.typeId() == QMetaType::QVariantMap) {
        const QVariantMap in = v.toMap();
        QVariantMap out;
        for (auto it = in.cbegin(); it != in.cend(); ++it) {
            out.insert(it.key(), normalizeJsVariant(it.value()));
        }
        return out;
    }
    if (v.typeId() == QMetaType::QVariantList) {
        const QVariantList in = v.toList();
        QVariantList out;
        out.reserve(in.size());
        for (const QVariant& item : in) {
            out.append(normalizeJsVariant(item));
        }
        return out;
    }
    return v;
}

QVariantMap KeplrBackend::invokeWithStatus(const QString& method, const QVariantMap& args) {
    if (!m_core) return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), QStringLiteral("Core not initialized")}};
    const QByteArray mBytes = method.toUtf8();
    const QVariantMap cleanArgs = normalizeJsVariant(args).toMap();
    const QByteArray aBytes = QJsonDocument(QJsonObject::fromVariantMap(cleanArgs)).toJson(QJsonDocument::Compact);
    char* raw = keplr_core_invoke(m_core, mBytes.constData(), aBytes.constData());
    if (!raw) return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), QStringLiteral("Empty core response")}};
    const QByteArray respBytes(raw);
    keplr_free_string(raw);
    return QJsonDocument::fromJson(respBytes).toVariant().toMap();
}

QVariant KeplrBackend::invoke(const QString& method, const QVariantMap& args) {
    const QVariantMap map = invokeWithStatus(method, args);
    if (!map.value(QStringLiteral("ok")).toBool()) {
        const QString err = map.value(QStringLiteral("error")).toString();
        if (!err.isEmpty()) emit errorOccurred(err);
        return {};
    }
    return map.value(QStringLiteral("data"));
}

void KeplrBackend::setSetting(const QString& key, const QVariant& value) {
    if (key == QStringLiteral("playback.seekStepSeconds") || key == QStringLiteral("playback.seekStepSmallSec")) {
        const int clamped = qBound(1, qRound(value.toDouble()), 60);
        m_settings.insert(QStringLiteral("playback.seekStepSeconds"), clamped);
        m_settings.insert(QStringLiteral("playback.seekStepSmallSec"), clamped);
    } else if (key == QStringLiteral("subtitles.scalePercent")) {
        const int pct = qBound(50, qRound(value.toDouble()), 200);
        m_settings.insert(QStringLiteral("subtitles.scalePercent"), pct);
        m_settings.insert(QStringLiteral("subtitles.scale"), qBound(0.5, pct / 100.0, 2.0));
    } else if (key == QStringLiteral("subtitles.scale")) {
        const double raw = value.toDouble();
        const double norm = qBound(0.5, raw > 3.0 ? (raw / 100.0) : raw, 2.0);
        const int pct = qBound(50, qRound(norm * 100.0), 200);
        m_settings.insert(QStringLiteral("subtitles.scale"), norm);
        m_settings.insert(QStringLiteral("subtitles.scalePercent"), pct);
    } else if (key == QStringLiteral("subtitles.fontSize")) {
        m_settings.insert(key, qBound(24, qRound(value.toDouble()), 64));
    } else if (key == QStringLiteral("appearance.interfaceMode")) {
        const QString norm = (value.toString() == QStringLiteral("minimal")) ? QStringLiteral("minimal") : QStringLiteral("standard");
        m_settings.insert(key, norm);
    } else {
        m_settings.insert(key, value);
    }
    invoke(QStringLiteral("settings.set"), {{QStringLiteral("key"), key}, {QStringLiteral("value"), value}});
    emit settingsChanged();
}

void KeplrBackend::refreshThemesAndLayouts() {
    const QVariantMap tState = invoke(QStringLiteral("theme.getState")).toMap();
    m_theme = tState.value(QStringLiteral("active")).toMap();
    m_themes = tState.value(QStringLiteral("available")).toList();

    const QVariantMap lState = invoke(QStringLiteral("layout.getState")).toMap();
    m_layout = lState.value(QStringLiteral("active")).toMap();
    m_layouts = lState.value(QStringLiteral("available")).toList();

    emit themeChanged();
    emit themesListChanged();
    emit layoutChanged();
    emit layoutsListChanged();
}

void KeplrBackend::refreshShortcuts() {
    m_shortcuts = invoke(QStringLiteral("shortcuts.list")).toList();
    emit shortcutsChanged();
}

bool KeplrBackend::setShortcut(const QString& actionId, const QString& sequence) {
    if (actionId.isEmpty() || sequence.trimmed().isEmpty()) return false;
    const QVariant res = invoke(QStringLiteral("shortcuts.set"), {
        {QStringLiteral("actionId"), actionId},
        {QStringLiteral("keySeq"), sequence.trimmed()},
        {QStringLiteral("force"), true}
    });
    if (res.isValid() && !res.isNull()) {
        m_shortcuts = res.toList();
        emit shortcutsChanged();
    } else {
        refreshShortcuts();
    }
    return true;
}

void KeplrBackend::resetShortcutsToDefault() {
    const QVariant res = invoke(QStringLiteral("shortcuts.reset"));
    if (res.isValid() && !res.isNull()) {
        m_shortcuts = res.toList();
        emit shortcutsChanged();
    } else {
        refreshShortcuts();
    }
    showToast(QStringLiteral("Shortcuts reset to defaults"));
}

QString KeplrBackend::shortcutFor(const QString& actionId, const QVariantList& /*reactiveGuard*/) const {
    for (const QVariant& v : m_shortcuts) {
        const QVariantMap m = v.toMap();
        if (m.value(QStringLiteral("id")).toString() == actionId) {
            return m.value(QStringLiteral("currentKey")).toString();
        }
    }
    return {};
}

void KeplrBackend::applyTheme(const QString& themeId) {
    const QVariantMap t = invoke(QStringLiteral("theme.apply"), {{QStringLiteral("themeId"), themeId}}).toMap();
    if (!t.isEmpty()) {
        m_theme = t;
        m_settings.insert(QStringLiteral("appearance.themeId"), themeId);
        emit themeChanged();
        emit settingsChanged();
        showToast(QStringLiteral("Theme: %1").arg(t.value(QStringLiteral("name")).toString()));
    }
}

void KeplrBackend::updateTheme(const QVariantMap& themeDef) {
    const QVariantMap t = invoke(QStringLiteral("theme.updateActive"), {{QStringLiteral("theme"), themeDef}}).toMap();
    if (!t.isEmpty()) {
        m_theme = t;
        emit themeChanged();
    }
}

void KeplrBackend::saveCustomTheme(const QString& name) {
    const QVariantMap t = invoke(QStringLiteral("theme.saveCustom"), {{QStringLiteral("name"), name}, {QStringLiteral("theme"), m_theme}}).toMap();
    if (!t.isEmpty()) {
        refreshThemesAndLayouts();
        showToast(QStringLiteral("Saved theme: %1").arg(name));
    }
}

bool KeplrBackend::exportTheme(const QString& filePath) {
    invoke(QStringLiteral("theme.export"), {{QStringLiteral("path"), filePath}});
    showToast(QStringLiteral("Theme exported"));
    return true;
}

bool KeplrBackend::importTheme(const QString& filePath) {
    const QVariantMap t = invoke(QStringLiteral("theme.import"), {{QStringLiteral("path"), filePath}}).toMap();
    if (!t.isEmpty()) {
        refreshThemesAndLayouts();
        return true;
    }
    return false;
}

void KeplrBackend::applyLayout(const QString& layoutId) {
    const QVariantMap l = invoke(QStringLiteral("layout.apply"), {{QStringLiteral("layoutId"), layoutId}}).toMap();
    if (!l.isEmpty()) {
        m_layout = l;
        m_settings.insert(QStringLiteral("appearance.layoutId"), layoutId);
        m_settings.insert(QStringLiteral("appearance.interfaceMode"), l.value(QStringLiteral("interfaceMode")));
        emit layoutChanged();
        emit settingsChanged();
    }
}

void KeplrBackend::updateLayout(const QVariantMap& layoutDef) {
    const QVariantMap l = invoke(QStringLiteral("layout.updateActive"), {{QStringLiteral("layout"), layoutDef}}).toMap();
    if (!l.isEmpty()) {
        m_layout = l;
        emit layoutChanged();
    }
}

void KeplrBackend::saveCustomLayout(const QString& name) {
    invoke(QStringLiteral("layout.saveCustom"), {{QStringLiteral("name"), name}, {QStringLiteral("layout"), m_layout}});
    refreshThemesAndLayouts();
}

void KeplrBackend::restoreDefaultLayout() {
    const QVariantMap l = invoke(QStringLiteral("layout.restoreDefault")).toMap();
    if (!l.isEmpty()) {
        m_layout = l;
        emit layoutChanged();
    }
}

QString KeplrBackend::interfaceMode() const {
    const QString m = m_layout.value(QStringLiteral("interfaceMode"), QStringLiteral("standard")).toString();
    return (m == QStringLiteral("minimal")) ? QStringLiteral("minimal") : QStringLiteral("standard");
}

void KeplrBackend::setInterfaceMode(const QString& mode) {
    const QString normMode = (mode == QStringLiteral("minimal")) ? QStringLiteral("minimal") : QStringLiteral("standard");
    QVariantMap next = m_layout;
    next.insert(QStringLiteral("interfaceMode"), normMode);
    if (normMode == QStringLiteral("minimal") && m_settings.value(QStringLiteral("appearance.autoHidePlaylistInMinimal"), true).toBool()) {
        next.insert(QStringLiteral("playlistVisible"), false);
    }
    setSetting(QStringLiteral("appearance.interfaceMode"), normMode);
    updateLayout(next);
    showToast(QStringLiteral("Mode: %1").arg(normMode.left(1).toUpper() + normMode.mid(1)));
}

void KeplrBackend::cycleRepeatMode() {
    if (m_repeatMode == QStringLiteral("off")) setRepeatMode(QStringLiteral("all"));
    else if (m_repeatMode == QStringLiteral("all")) setRepeatMode(QStringLiteral("one"));
    else setRepeatMode(QStringLiteral("off"));
}

void KeplrBackend::setRepeatMode(const QString& mode) {
    const QString norm = (mode == QStringLiteral("all") || mode == QStringLiteral("one")) ? mode : QStringLiteral("off");
    if (m_repeatMode == norm) return;
    m_repeatMode = norm;
    setSetting(QStringLiteral("playlist.repeatMode"), norm);
    emit repeatModeChanged();
    const QString label = norm == QStringLiteral("one") ? QStringLiteral("Repeat One")
                        : norm == QStringLiteral("all") ? QStringLiteral("Repeat All")
                        : QStringLiteral("Repeat Off");
    showToast(label);
}

void KeplrBackend::setShuffle(bool on) {
    if (m_shuffle == on) return;
    m_shuffle = on;
    setSetting(QStringLiteral("playlist.shuffle"), on);
    emit shuffleChanged();
    showToast(on ? QStringLiteral("Shuffle On") : QStringLiteral("Shuffle Off"));
}

bool KeplrBackend::playlistVisible() const {
    return m_layout.value(QStringLiteral("playlistVisible"), false).toBool();
}

void KeplrBackend::setPlaylistVisible(bool visible) {
    QVariantMap next = m_layout;
    next.insert(QStringLiteral("playlistVisible"), visible);
    updateLayout(next);
}

QString KeplrBackend::sidebarSide() const {
    return m_layout.value(QStringLiteral("sidebarSide"), QStringLiteral("right")).toString();
}

void KeplrBackend::setSidebarSide(const QString& side) {
    QVariantMap next = m_layout;
    next.insert(QStringLiteral("sidebarSide"), side == QStringLiteral("left") ? QStringLiteral("left") : QStringLiteral("right"));
    updateLayout(next);
}

int KeplrBackend::playlistWidth() const {
    return m_layout.value(QStringLiteral("playlistWidth"), 340).toInt();
}

void KeplrBackend::setPlaylistWidth(int w) {
    QVariantMap next = m_layout;
    next.insert(QStringLiteral("playlistWidth"), qBound(240, w, 620));
    updateLayout(next);
}

bool KeplrBackend::alwaysOnTop() const {
    return m_layout.value(QStringLiteral("alwaysOnTop"), false).toBool();
}

void KeplrBackend::setAlwaysOnTop(bool top) {
    QVariantMap next = m_layout;
    next.insert(QStringLiteral("alwaysOnTop"), top);
    updateLayout(next);
}

int KeplrBackend::seekStepSeconds() const {
    const QVariant v = m_settings.contains(QStringLiteral("playback.seekStepSeconds"))
        ? m_settings.value(QStringLiteral("playback.seekStepSeconds"))
        : m_settings.value(QStringLiteral("playback.seekStepSmallSec"), 5);
    return qBound(1, qRound(v.toDouble()), 60);
}

void KeplrBackend::setPipActive(bool active) {
    if (m_pipActive == active) return;
    m_pipActive = active;
    emit pipActiveChanged();
}

void KeplrBackend::showToast(const QString& msg) {
    m_osdToast = msg;
    emit osdToastChanged();
    m_toastTimer.start();
}

void KeplrBackend::copyToClipboard(const QString& text) {
    if (auto* cb = QGuiApplication::clipboard()) {
        cb->setText(text);
        showToast(QStringLiteral("Copied to clipboard"));
    }
}

QString KeplrBackend::formatDuration(double seconds) const {
    if (seconds < 0 || !std::isfinite(seconds)) return QStringLiteral("00:00");
    const qint64 tot = static_cast<qint64>(seconds);
    const qint64 h = tot / 3600;
    const qint64 m = (tot % 3600) / 60;
    const qint64 s = tot % 60;
    if (h > 0) {
        return QStringLiteral("%1:%2:%3")
            .arg(h)
            .arg(m, 2, 10, QLatin1Char('0'))
            .arg(s, 2, 10, QLatin1Char('0'));
    }
    return QStringLiteral("%1:%2")
        .arg(m, 2, 10, QLatin1Char('0'))
        .arg(s, 2, 10, QLatin1Char('0'));
}

QString KeplrBackend::formatBytes(qint64 bytes) const {
    if (bytes <= 0) return QStringLiteral("—");
    const double kb = 1024.0;
    const double mb = kb * 1024.0;
    const double gb = mb * 1024.0;
    if (bytes >= gb) return QStringLiteral("%1 GB").arg(bytes / gb, 0, 'f', 2);
    if (bytes >= mb) return QStringLiteral("%1 MB").arg(bytes / mb, 0, 'f', 1);
    if (bytes >= kb) return QStringLiteral("%1 KB").arg(bytes / kb, 0, 'f', 0);
    return QStringLiteral("%1 B").arg(bytes);
}

QString KeplrBackend::actionForKeyEvent(int key, int modifiers) const {
    if (key == Qt::Key_Control || key == Qt::Key_Shift || key == Qt::Key_Alt || key == Qt::Key_Meta || key == 0) {
        return {};
    }
    QStringList parts;
    if (modifiers & Qt::ControlModifier) parts << QStringLiteral("Ctrl");
    if (modifiers & Qt::ShiftModifier) parts << QStringLiteral("Shift");
    if (modifiers & Qt::AltModifier) parts << QStringLiteral("Alt");

    QString k;
    switch (key) {
        case Qt::Key_Space: k = QStringLiteral("Space"); break;
        case Qt::Key_Left: k = QStringLiteral("Left"); break;
        case Qt::Key_Right: k = QStringLiteral("Right"); break;
        case Qt::Key_Up: k = QStringLiteral("Up"); break;
        case Qt::Key_Down: k = QStringLiteral("Down"); break;
        case Qt::Key_Return:
        case Qt::Key_Enter: k = QStringLiteral("Return"); break;
        case Qt::Key_Backspace: k = QStringLiteral("Backspace"); break;
        default: k = QKeySequence(key).toString(QKeySequence::PortableText); break;
    }
    parts << k;
    const QString seq = parts.join(QLatin1Char('+'));

    for (const QVariant& v : m_shortcuts) {
        const QVariantMap m = v.toMap();
        QString cur = m.value(QStringLiteral("currentKey")).toString();
        if (cur == QStringLiteral("Alt+Enter")) cur = QStringLiteral("Alt+Return");
        if (!cur.isEmpty() && cur.compare(seq, Qt::CaseInsensitive) == 0) {
            return m.value(QStringLiteral("id")).toString();
        }
    }
    return {};
}

void KeplrBackend::triggerShortcutAction(const QString& actionId) {
    const double stepSmall = static_cast<double>(seekStepSeconds());
    const double stepLarge = m_settings.value(QStringLiteral("playback.seekStepLargeSec"), 30).toDouble();

    if (actionId == QStringLiteral("playback.playPause")) togglePause();
    else if (actionId == QStringLiteral("playback.stop")) stop();
    else if (actionId == QStringLiteral("playback.frameStepFwd")) invoke(QStringLiteral("playback.frameStep"), {{QStringLiteral("forward"), true}});
    else if (actionId == QStringLiteral("playback.frameStepBack")) invoke(QStringLiteral("playback.frameStep"), {{QStringLiteral("forward"), false}});
    else if (actionId == QStringLiteral("playback.speedUp")) {
        const double sp = qMin(8.0, m_playback.value(QStringLiteral("speed"), 1.0).toDouble() + 0.1);
        invoke(QStringLiteral("playback.setSpeed"), {{QStringLiteral("speed"), sp}});
        showToast(QStringLiteral("Speed %1x").arg(sp, 0, 'f', 2));
    } else if (actionId == QStringLiteral("playback.speedDown")) {
        const double sp = qMax(0.1, m_playback.value(QStringLiteral("speed"), 1.0).toDouble() - 0.1);
        invoke(QStringLiteral("playback.setSpeed"), {{QStringLiteral("speed"), sp}});
        showToast(QStringLiteral("Speed %1x").arg(sp, 0, 'f', 2));
    } else if (actionId == QStringLiteral("playback.speedReset")) {
        invoke(QStringLiteral("playback.setSpeed"), {{QStringLiteral("speed"), 1.0}});
        showToast(QStringLiteral("Speed 1.0x"));
    } else if (actionId == QStringLiteral("playback.abRepeat")) {
        invoke(QStringLiteral("playback.toggleAbLoop"));
    } else if (actionId == QStringLiteral("seek.backSmall")) seekRelative(-stepSmall);
    else if (actionId == QStringLiteral("seek.fwdSmall")) seekRelative(stepSmall);
    else if (actionId == QStringLiteral("seek.backLarge")) seekRelative(-stepLarge);
    else if (actionId == QStringLiteral("seek.fwdLarge")) seekRelative(stepLarge);
    else if (actionId == QStringLiteral("audio.volumeUp")) setVolume(m_playback.value(QStringLiteral("volume"), 85).toInt() + 5);
    else if (actionId == QStringLiteral("audio.volumeDown")) setVolume(m_playback.value(QStringLiteral("volume"), 85).toInt() - 5);
    else if (actionId == QStringLiteral("audio.mute")) toggleMute();
    else if (actionId == QStringLiteral("audio.cycleTrack")) invoke(QStringLiteral("playback.cycleAudio"));
    else if (actionId == QStringLiteral("subtitles.cycleTrack")) invoke(QStringLiteral("playback.cycleSubtitle"));
    else if (actionId == QStringLiteral("subtitles.toggle")) {
        const bool vis = m_playback.value(QStringLiteral("subtitlesVisible"), true).toBool();
        invoke(QStringLiteral("playback.setSubtitlesVisible"), {{QStringLiteral("visible"), !vis}});
    } else if (actionId == QStringLiteral("window.fullscreen")) emit toggleFullscreenRequested();
    else if (actionId == QStringLiteral("window.pip")) setPipActive(!m_pipActive);
    else if (actionId == QStringLiteral("video.screenshot")) {
        const bool incSubs = m_settings.value(QStringLiteral("video.screenshotIncludeSubs"), true).toBool();
        invoke(QStringLiteral("playback.screenshot"), {{QStringLiteral("includeSubs"), incSubs}});
        showToast(QStringLiteral("Screenshot saved"));
    } else if (actionId == QStringLiteral("video.statsOverlay")) {
        emit openMediaInfoRequested();
    } else if (actionId == QStringLiteral("playlist.next")) playNext();
    else if (actionId == QStringLiteral("playlist.prev")) playPrevious();
    else if (actionId == QStringLiteral("playlist.togglePanel")) setPlaylistVisible(!playlistVisible());
    else if (actionId == QStringLiteral("clip.markStart")) {
        setClipStartSec(m_playback.value(QStringLiteral("position"), 0.0).toDouble());
        showToast(QStringLiteral("Clip In: %1").arg(formatDuration(m_clipStartSec)));
    } else if (actionId == QStringLiteral("clip.markEnd")) {
        setClipEndSec(m_playback.value(QStringLiteral("position"), 0.0).toDouble());
        showToast(QStringLiteral("Clip Out: %1").arg(formatDuration(m_clipEndSec)));
    } else if (actionId == QStringLiteral("file.open")) emit openFileDialogRequested();
    else if (actionId == QStringLiteral("file.openUrl")) emit openUrlDialogRequested();
}

QVariantMap KeplrBackend::registerFileAssociations() {
    return WindowsAssoc::registerFileAssociations();
}

bool KeplrBackend::isFileAssociationsRegistered() const {
    return WindowsAssoc::isFileAssociationsRegistered();
}

void KeplrBackend::refreshPlugins() {
    m_plugins = invoke(QStringLiteral("plugins.list")).toList();
    emit pluginsChanged();
}

QVariantMap KeplrBackend::installPluginArchive(const QString& fileUrlOrPath) {
    const QString p = urlToLocalPath(fileUrlOrPath);
    const QVariantMap res = invokeWithStatus(QStringLiteral("plugins.installArchive"), {{QStringLiteral("filePath"), p}});
    if (res.value(QStringLiteral("ok")).toBool()) {
        refreshPlugins();
        refreshThemesAndLayouts();
    }
    return res;
}

QVariantMap KeplrBackend::installPluginFolder(const QString& dirUrlOrPath) {
    const QString p = urlToLocalPath(dirUrlOrPath);
    const QVariantMap res = invokeWithStatus(QStringLiteral("plugins.installFolder"), {{QStringLiteral("dirPath"), p}});
    if (res.value(QStringLiteral("ok")).toBool()) {
        refreshPlugins();
        refreshThemesAndLayouts();
    }
    return res;
}

QString KeplrBackend::pluginAssetUrl(const QString& pluginPath, const QString& relativeFile) const {
    const QString rel = relativeFile.trimmed();
    if (pluginPath.isEmpty() || rel.isEmpty() || rel.contains(QStringLiteral("..")) || rel.contains(QLatin1Char(':'))) {
        return {};
    }
    const QDir baseDir(pluginPath);
    const QString absPath = QDir::cleanPath(baseDir.filePath(rel));
    const QString baseClean = QDir::cleanPath(baseDir.absolutePath());
    if (!absPath.startsWith(baseClean + QLatin1Char('/')) && absPath != baseClean) {
        return {};
    }
    const QFileInfo fi(absPath);
    if (!fi.isFile()) return {};
    return QUrl::fromLocalFile(absPath).toString();
}

QVariantMap KeplrBackend::pluginHttpRequest(const QString& pluginId, const QString& requestId,
                                            const QString& method, const QString& url,
                                            const QVariantMap& headers, const QVariant& body) {
    QVariantMap args;
    args.insert(QStringLiteral("pluginId"), pluginId);
    args.insert(QStringLiteral("requestId"), requestId);
    args.insert(QStringLiteral("method"), method);
    args.insert(QStringLiteral("url"), url);
    args.insert(QStringLiteral("headers"), headers);
    args.insert(QStringLiteral("body"), body);
    return invokeWithStatus(QStringLiteral("plugins.httpRequestAsync"), args);
}

void KeplrBackend::playPluginMedia(const QString& pluginId, const QString& pluginName,
                                   const QString& url, const QString& title,
                                   double startAtSec,
                                   const QVariantList& queue, int queueIndex) {
    if (!m_core) return;
    if (!queue.isEmpty()) {
        setCustomQueue(queue, queueIndex);
    } else {
        m_adHocQueue.clear();
    }
    m_activeMediaPluginId = pluginId;
    m_activeMediaPluginName = pluginName.isEmpty() ? pluginId : pluginName;
    emit activeMediaPluginChanged();
    const QString normalized = urlToLocalPath(url);
    keplr_core_load_file(m_core, normalized.toUtf8().constData(), title.toUtf8().constData(), startAtSec);
}

void KeplrBackend::exitPluginMediaToWorkspace() {
    const QString pid = m_activeMediaPluginId;
    stop();
    if (!pid.isEmpty()) {
        emit openPluginWorkspaceRequested(pid);
    }
}

bool KeplrBackend::openDefaultAppsSettings() const {
    return WindowsAssoc::openDefaultAppsSettings();
}

} // namespace keplr
