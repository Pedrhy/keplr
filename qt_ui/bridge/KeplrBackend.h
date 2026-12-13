#pragma once

#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include <QString>
#include <QTimer>

struct KeplrCoreHandle;

namespace keplr {

class KeplrBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap playback READ playback NOTIFY playbackChanged)
    Q_PROPERTY(QVariantMap stats READ stats NOTIFY statsChanged)
    Q_PROPERTY(QVariantMap theme READ theme NOTIFY themeChanged)
    Q_PROPERTY(QVariantList themes READ themes NOTIFY themesListChanged)
    Q_PROPERTY(QVariantMap layout READ layout NOTIFY layoutChanged)
    Q_PROPERTY(QVariantList layouts READ layouts NOTIFY layoutsListChanged)
    Q_PROPERTY(QVariantMap settings READ settings NOTIFY settingsChanged)
    Q_PROPERTY(QVariantList shortcuts READ shortcuts NOTIFY shortcutsChanged)
    Q_PROPERTY(QVariantMap spectrum READ spectrum NOTIFY spectrumChanged)
    Q_PROPERTY(QVariantList recordingJobs READ recordingJobs NOTIFY recordingJobsChanged)
    Q_PROPERTY(QVariantMap importProgress READ importProgress NOTIFY importProgressChanged)
    Q_PROPERTY(QVariantMap libraryProgress READ libraryProgress NOTIFY libraryProgressChanged)

    // UI mode & playback state shortcuts for clean QML bindings
    Q_PROPERTY(QString interfaceMode READ interfaceMode WRITE setInterfaceMode NOTIFY layoutChanged)
    Q_PROPERTY(QString repeatMode READ repeatMode NOTIFY repeatModeChanged)
    Q_PROPERTY(bool shuffle READ shuffle WRITE setShuffle NOTIFY shuffleChanged)
    Q_PROPERTY(bool playlistVisible READ playlistVisible WRITE setPlaylistVisible NOTIFY layoutChanged)
    Q_PROPERTY(QString sidebarSide READ sidebarSide WRITE setSidebarSide NOTIFY layoutChanged)
    Q_PROPERTY(int playlistWidth READ playlistWidth WRITE setPlaylistWidth NOTIFY layoutChanged)
    Q_PROPERTY(bool alwaysOnTop READ alwaysOnTop WRITE setAlwaysOnTop NOTIFY layoutChanged)
    Q_PROPERTY(bool pipActive READ pipActive WRITE setPipActive NOTIFY pipActiveChanged)
    Q_PROPERTY(int seekStepSeconds READ seekStepSeconds NOTIFY settingsChanged)
    Q_PROPERTY(QString osdToast READ osdToast NOTIFY osdToastChanged)

    Q_PROPERTY(double clipStartSec READ clipStartSec WRITE setClipStartSec NOTIFY clipRangeChanged)
    Q_PROPERTY(double clipEndSec READ clipEndSec WRITE setClipEndSec NOTIFY clipRangeChanged)
    Q_PROPERTY(int activeQueueIndex READ activeQueueIndex NOTIFY queueChanged)
    Q_PROPERTY(int activeQueuePlaylistId READ activeQueuePlaylistId NOTIFY queueChanged)
    Q_PROPERTY(QVariantList plugins READ plugins NOTIFY pluginsChanged)
    Q_PROPERTY(QString activeMediaPluginId READ activeMediaPluginId NOTIFY activeMediaPluginChanged)
    Q_PROPERTY(QString activeMediaPluginName READ activeMediaPluginName NOTIFY activeMediaPluginChanged)

public:
    explicit KeplrBackend(QObject* parent = nullptr);
    ~KeplrBackend() override;

    bool initialize();
    void shutdown();

    KeplrCoreHandle* coreHandle() const { return m_core; }
    void* rawMpvHandle() const;

    QVariantMap playback() const { return m_playback; }
    QVariantMap stats() const { return m_stats; }
    QVariantMap theme() const { return m_theme; }
    QVariantList themes() const { return m_themes; }
    QVariantMap layout() const { return m_layout; }
    QVariantList layouts() const { return m_layouts; }
    QVariantMap settings() const { return m_settings; }
    QVariantList shortcuts() const { return m_shortcuts; }
    QVariantMap spectrum() const { return m_spectrum; }
    QVariantList recordingJobs() const { return m_recordingJobs; }
    QVariantMap importProgress() const { return m_importProgress; }
    QVariantMap libraryProgress() const { return m_libraryProgress; }

    QString interfaceMode() const;
    void setInterfaceMode(const QString& mode);

    QString repeatMode() const { return m_repeatMode; }
    bool shuffle() const { return m_shuffle; }
    void setShuffle(bool on);

    bool playlistVisible() const;
    void setPlaylistVisible(bool visible);

    QString sidebarSide() const;
    void setSidebarSide(const QString& side);

    int playlistWidth() const;
    void setPlaylistWidth(int w);

    bool alwaysOnTop() const;
    void setAlwaysOnTop(bool top);

    bool pipActive() const { return m_pipActive; }
    void setPipActive(bool active);
    int seekStepSeconds() const;

    QString osdToast() const { return m_osdToast; }
    double clipStartSec() const { return m_clipStartSec; }
    void setClipStartSec(double v) { m_clipStartSec = v; emit clipRangeChanged(); }
    double clipEndSec() const { return m_clipEndSec; }
    void setClipEndSec(double v) { m_clipEndSec = v; emit clipRangeChanged(); }
    int activeQueueIndex() const { return m_queueIndex; }
    int activeQueuePlaylistId() const { return m_queuePlaylistId; }

    // Fast-path playback actions
    Q_INVOKABLE void loadFile(const QString& pathOrUrl, const QString& titleOverride = QString(), double startAtSec = -1.0);
    Q_INVOKABLE void togglePause();
    Q_INVOKABLE void play();
    Q_INVOKABLE void pause();
    Q_INVOKABLE void stop();
    Q_INVOKABLE void seekAbsolute(double seconds);
    Q_INVOKABLE void seekRelative(double delta);
    Q_INVOKABLE void setVolume(int vol);
    Q_INVOKABLE void toggleMute();

    // Queue & Repeat
    Q_INVOKABLE void cycleRepeatMode();
    Q_INVOKABLE void setRepeatMode(const QString& mode);
    Q_INVOKABLE void setActiveQueue(int playlistId, const QString& search, const QString& group,
                                      bool favoritesOnly, bool recentOnly, const QString& sortBy, int currentIndex);
    Q_INVOKABLE void setCustomQueue(const QVariantList& entries, int currentIndex = 0);
    Q_INVOKABLE void playNext();
    Q_INVOKABLE void playPrevious();

    // Generic Rust Core RPC + helpers
    Q_INVOKABLE QVariant invoke(const QString& method, const QVariantMap& args = QVariantMap());
    Q_INVOKABLE QVariantMap invokeWithStatus(const QString& method, const QVariantMap& args = QVariantMap());
    Q_INVOKABLE void refreshPlugins();
    Q_INVOKABLE QVariantList plugins() const { return m_plugins; }
    Q_INVOKABLE QString activeMediaPluginId() const { return m_activeMediaPluginId; }
    Q_INVOKABLE QString activeMediaPluginName() const { return m_activeMediaPluginName; }
    Q_INVOKABLE QVariantMap installPluginArchive(const QString& fileUrlOrPath);
    Q_INVOKABLE QVariantMap installPluginFolder(const QString& dirUrlOrPath);
    Q_INVOKABLE QString pluginAssetUrl(const QString& pluginPath, const QString& relativeFile) const;
    Q_INVOKABLE QVariantMap pluginHttpRequest(const QString& pluginId, const QString& requestId,
                                              const QString& method, const QString& url,
                                              const QVariantMap& headers = QVariantMap(),
                                              const QVariant& body = QVariant());
    Q_INVOKABLE void playPluginMedia(const QString& pluginId, const QString& pluginName,
                                     const QString& url, const QString& title,
                                     double startAtSec = 0.0,
                                     const QVariantList& queue = QVariantList(), int queueIndex = 0);
    Q_INVOKABLE void exitPluginMediaToWorkspace();
    Q_INVOKABLE void setSetting(const QString& key, const QVariant& value);
    Q_INVOKABLE void applyTheme(const QString& themeId);
    Q_INVOKABLE void updateTheme(const QVariantMap& themeDef);
    Q_INVOKABLE void saveCustomTheme(const QString& name);
    Q_INVOKABLE bool exportTheme(const QString& filePath);
    Q_INVOKABLE bool importTheme(const QString& filePath);
    Q_INVOKABLE void applyLayout(const QString& layoutId);
    Q_INVOKABLE void updateLayout(const QVariantMap& layoutDef);
    Q_INVOKABLE void saveCustomLayout(const QString& name);
    Q_INVOKABLE void restoreDefaultLayout();
    Q_INVOKABLE void refreshThemesAndLayouts();
    Q_INVOKABLE void refreshShortcuts();
    Q_INVOKABLE bool setShortcut(const QString& actionId, const QString& sequence);
    Q_INVOKABLE void resetShortcutsToDefault();
    Q_INVOKABLE QString shortcutFor(const QString& actionId, const QVariantList& reactiveGuard = QVariantList()) const;
    Q_INVOKABLE void triggerShortcutAction(const QString& actionId);
    Q_INVOKABLE QString actionForKeyEvent(int key, int modifiers) const;
    Q_INVOKABLE void showToast(const QString& msg);
    Q_INVOKABLE void copyToClipboard(const QString& text);
    Q_INVOKABLE QString urlToLocalPath(const QString& urlOrPath) const;
    Q_INVOKABLE QString formatDuration(double seconds) const;
    Q_INVOKABLE QString formatBytes(qint64 bytes) const;
    Q_INVOKABLE QVariantMap registerFileAssociations();
    Q_INVOKABLE bool isFileAssociationsRegistered() const;
    Q_INVOKABLE bool openDefaultAppsSettings() const;

signals:
    void playbackChanged();
    void statsChanged();
    void themeChanged();
    void themesListChanged();
    void layoutChanged();
    void layoutsListChanged();
    void settingsChanged();
    void shortcutsChanged();
    void spectrumChanged();
    void recordingJobsChanged();
    void importProgressChanged();
    void libraryProgressChanged();
    void repeatModeChanged();
    void shuffleChanged();
    void pipActiveChanged();
    void osdToastChanged();
    void clipRangeChanged();
    void queueChanged();
    void customQueueItemActivated(const QVariantMap& item);
    void pluginsChanged();
    void pluginHttpResponse(const QString& pluginId, const QString& requestId, const QVariantMap& response);
    void activeMediaPluginChanged();
    void openPluginWorkspaceRequested(const QString& pluginId);
    void errorOccurred(const QString& message);
    void toggleFullscreenRequested();
    void openFileDialogRequested();
    void openUrlDialogRequested();
    void openMediaInfoRequested();
    void openSettingsRequested();

private:
    static void onRustEvent(const char* eventName, const char* payloadJson, void* userData);
    void handleEventOnMainThread(const QString& eventName, const QString& payloadJson);
    void handleEndOfFile();
    void playQueueAt(int index);

    KeplrCoreHandle* m_core = nullptr;
    QVariantMap m_playback;
    QVariantMap m_stats;
    QVariantMap m_theme;
    QVariantList m_themes;
    QVariantMap m_layout;
    QVariantList m_layouts;
    QVariantMap m_settings;
    QVariantList m_shortcuts;
    QVariantMap m_spectrum;
    QVariantList m_recordingJobs;
    QVariantMap m_importProgress;
    QVariantMap m_libraryProgress;

    QString m_repeatMode = QStringLiteral("off");
    bool m_shuffle = false;
    bool m_pipActive = false;
    QString m_osdToast;
    QTimer m_toastTimer;

    double m_clipStartSec = 0.0;
    double m_clipEndSec = 10.0;

    int m_queuePlaylistId = -1;
    QString m_queueSearch;
    QString m_queueGroup = QStringLiteral("All");
    bool m_queueFavOnly = false;
    bool m_queueRecentOnly = false;
    QString m_queueSortBy = QStringLiteral("position");
    int m_queueIndex = -1;
    int m_queueTotal = 0;
    QVariantList m_adHocQueue;
    QVariantList m_plugins;
    QString m_activeMediaPluginId;
    QString m_activeMediaPluginName;
};

} // namespace keplr
