#include "bridge/VirtualPlaylistModel.h"
#include "bridge/KeplrBackend.h"

namespace keplr {

VirtualPlaylistModel::VirtualPlaylistModel(QObject* parent)
    : QAbstractListModel(parent), m_pageCache(16) {}

int VirtualPlaylistModel::rowCount(const QModelIndex& parent) const {
    if (parent.isValid()) return 0;
    return m_totalCount;
}

QHash<int, QByteArray> VirtualPlaylistModel::roleNames() const {
    return {
        { ItemIdRole, "itemId" },
        { PlaylistIdRole, "playlistId" },
        { PositionRole, "position" },
        { TitleRole, "title" },
        { UrlRole, "url" },
        { DurationSecRole, "durationSec" },
        { GroupTitleRole, "groupTitle" },
        { TvgIdRole, "tvgId" },
        { TvgNameRole, "tvgName" },
        { TvgLogoRole, "tvgLogo" },
        { IsFavoriteRole, "isFavorite" },
        { PlayCountRole, "playCount" }
    };
}

void VirtualPlaylistModel::setBackend(KeplrBackend* b) {
    if (m_backend == b) return;
    m_backend = b;
    emit backendChanged();
    reload();
}

void VirtualPlaylistModel::setPlaylistId(int id) {
    if (m_playlistId == id) return;
    m_playlistId = id;
    emit queryChanged();
    reload();
}

void VirtualPlaylistModel::setSearch(const QString& s) {
    if (m_search == s) return;
    m_search = s;
    emit queryChanged();
    reload();
}

void VirtualPlaylistModel::setGroup(const QString& g) {
    if (m_group == g) return;
    m_group = g;
    emit queryChanged();
    reload();
}

void VirtualPlaylistModel::setFavoritesOnly(bool f) {
    if (m_favoritesOnly == f) return;
    m_favoritesOnly = f;
    emit queryChanged();
    reload();
}

void VirtualPlaylistModel::setRecentOnly(bool r) {
    if (m_recentOnly == r) return;
    m_recentOnly = r;
    emit queryChanged();
    reload();
}

void VirtualPlaylistModel::setSortBy(const QString& s) {
    if (m_sortBy == s) return;
    m_sortBy = s;
    emit queryChanged();
    reload();
}

void VirtualPlaylistModel::reload() {
    beginResetModel();
    m_pageCache.clear();
    m_totalCount = 0;

    if (m_backend) {
        QVariantMap q;
        if (m_playlistId > 0) q[QStringLiteral("playlistId")] = m_playlistId;
        q[QStringLiteral("search")] = m_search;
        q[QStringLiteral("group")] = m_group;
        q[QStringLiteral("favoritesOnly")] = m_favoritesOnly;
        q[QStringLiteral("recentOnly")] = m_recentOnly;
        q[QStringLiteral("sortBy")] = m_sortBy;
        q[QStringLiteral("offset")] = 0;
        q[QStringLiteral("limit")] = kPageSize;

        const QVariantMap res = m_backend->invoke(QStringLiteral("playlist.queryPage"), {{QStringLiteral("query"), q}}).toMap();
        m_totalCount = res.value(QStringLiteral("total")).toInt();
        auto* page = new QVariantList(res.value(QStringLiteral("items")).toList());
        m_pageCache.insert(0, page);
    }

    endResetModel();
    emit totalCountChanged();
}

const QVariantMap* VirtualPlaylistModel::ensureRowLoaded(int row) const {
    if (!m_backend || row < 0 || row >= m_totalCount) return nullptr;
    const int pageIdx = row / kPageSize;
    const int inPage = row % kPageSize;

    QVariantList* page = m_pageCache.object(pageIdx);
    if (!page) {
        QVariantMap q;
        if (m_playlistId > 0) q[QStringLiteral("playlistId")] = m_playlistId;
        q[QStringLiteral("search")] = m_search;
        q[QStringLiteral("group")] = m_group;
        q[QStringLiteral("favoritesOnly")] = m_favoritesOnly;
        q[QStringLiteral("recentOnly")] = m_recentOnly;
        q[QStringLiteral("sortBy")] = m_sortBy;
        q[QStringLiteral("offset")] = pageIdx * kPageSize;
        q[QStringLiteral("limit")] = kPageSize;

        const QVariantMap res = m_backend->invoke(QStringLiteral("playlist.queryPage"), {{QStringLiteral("query"), q}}).toMap();
        page = new QVariantList(res.value(QStringLiteral("items")).toList());
        m_pageCache.insert(pageIdx, page);
    }

    if (inPage < 0 || inPage >= page->size()) return nullptr;
    thread_local QVariantMap scratch;
    scratch = page->at(inPage).toMap();
    return &scratch;
}

QVariant VirtualPlaylistModel::data(const QModelIndex& index, int role) const {
    if (!index.isValid()) return {};
    const QVariantMap* row = ensureRowLoaded(index.row());
    if (!row) return {};

    switch (role) {
        case ItemIdRole: return row->value(QStringLiteral("id"));
        case PlaylistIdRole: return row->value(QStringLiteral("playlistId"));
        case PositionRole: return row->value(QStringLiteral("position"));
        case TitleRole: return row->value(QStringLiteral("title"));
        case UrlRole: return row->value(QStringLiteral("url"));
        case DurationSecRole: return row->value(QStringLiteral("durationSec"));
        case GroupTitleRole: return row->value(QStringLiteral("groupTitle"));
        case TvgIdRole: return row->value(QStringLiteral("tvgId"));
        case TvgNameRole: return row->value(QStringLiteral("tvgName"));
        case TvgLogoRole: return row->value(QStringLiteral("tvgLogo"));
        case IsFavoriteRole: return row->value(QStringLiteral("isFavorite"));
        case PlayCountRole: return row->value(QStringLiteral("playCount"));
        default: return {};
    }
}

QVariantMap VirtualPlaylistModel::itemAt(int index) const {
    const QVariantMap* row = ensureRowLoaded(index);
    return row ? *row : QVariantMap{};
}

void VirtualPlaylistModel::toggleFavoriteAt(int index) {
    if (!m_backend) return;
    const QVariantMap item = itemAt(index);
    const int id = item.value(QStringLiteral("id")).toInt();
    if (id <= 0) return;

    const bool nextFav = m_backend->invoke(QStringLiteral("playlist.toggleFavorite"), {{QStringLiteral("itemId"), id}}).toBool();
    const int pageIdx = index / kPageSize;
    const int inPage = index % kPageSize;
    if (QVariantList* page = m_pageCache.object(pageIdx)) {
        if (inPage >= 0 && inPage < page->size()) {
            QVariantMap copy = page->at(inPage).toMap();
            copy[QStringLiteral("isFavorite")] = nextFav;
            (*page)[inPage] = copy;
        }
    }
    const QModelIndex mi = this->index(index);
    emit dataChanged(mi, mi, {IsFavoriteRole});
}

} // namespace keplr
