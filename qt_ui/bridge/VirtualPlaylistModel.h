#pragma once

#include <QAbstractListModel>
#include <QCache>
#include <QVariantList>
#include <QVariantMap>
#include "bridge/KeplrBackend.h"

namespace keplr {

/**
 * @brief Virtualized 50,000+ item playlist model backed by Rust SQLite WAL+FTS5 paging.
 * Keeps only a bounded LRU cache of pages in memory so QML ListView renders smoothly at 60+ FPS.
 */
class VirtualPlaylistModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(keplr::KeplrBackend* backend READ backend WRITE setBackend NOTIFY backendChanged)
    Q_PROPERTY(int playlistId READ playlistId WRITE setPlaylistId NOTIFY queryChanged)
    Q_PROPERTY(QString search READ search WRITE setSearch NOTIFY queryChanged)
    Q_PROPERTY(QString group READ group WRITE setGroup NOTIFY queryChanged)
    Q_PROPERTY(bool favoritesOnly READ favoritesOnly WRITE setFavoritesOnly NOTIFY queryChanged)
    Q_PROPERTY(bool recentOnly READ recentOnly WRITE setRecentOnly NOTIFY queryChanged)
    Q_PROPERTY(QString sortBy READ sortBy WRITE setSortBy NOTIFY queryChanged)
    Q_PROPERTY(int totalCount READ totalCount NOTIFY totalCountChanged)

public:
    enum Roles {
        ItemIdRole = Qt::UserRole + 1,
        PlaylistIdRole,
        PositionRole,
        TitleRole,
        UrlRole,
        DurationSecRole,
        GroupTitleRole,
        TvgIdRole,
        TvgNameRole,
        TvgLogoRole,
        IsFavoriteRole,
        PlayCountRole
    };

    explicit VirtualPlaylistModel(QObject* parent = nullptr);

    int rowCount(const QModelIndex& parent = QModelIndex()) const override;
    QVariant data(const QModelIndex& index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    KeplrBackend* backend() const { return m_backend; }
    void setBackend(KeplrBackend* b);

    int playlistId() const { return m_playlistId; }
    void setPlaylistId(int id);

    QString search() const { return m_search; }
    void setSearch(const QString& s);

    QString group() const { return m_group; }
    void setGroup(const QString& g);

    bool favoritesOnly() const { return m_favoritesOnly; }
    void setFavoritesOnly(bool f);

    bool recentOnly() const { return m_recentOnly; }
    void setRecentOnly(bool r);

    QString sortBy() const { return m_sortBy; }
    void setSortBy(const QString& s);

    int totalCount() const { return m_totalCount; }

    Q_INVOKABLE void reload();
    Q_INVOKABLE QVariantMap itemAt(int index) const;
    Q_INVOKABLE void toggleFavoriteAt(int index);

signals:
    void backendChanged();
    void queryChanged();
    void totalCountChanged();

private:
    const QVariantMap* ensureRowLoaded(int row) const;

    static constexpr int kPageSize = 128;

    KeplrBackend* m_backend = nullptr;
    int m_playlistId = -1; // <= 0 means All Playlists
    QString m_search;
    QString m_group = QStringLiteral("All");
    bool m_favoritesOnly = false;
    bool m_recentOnly = false;
    QString m_sortBy = QStringLiteral("position");
    int m_totalCount = 0;

    mutable QCache<int, QVariantList> m_pageCache;
};

} // namespace keplr
