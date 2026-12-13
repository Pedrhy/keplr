#include "bridge/ThumbnailProvider.h"
#include "keplr_core.h"

#include <QImage>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRunnable>
#include <QUrl>
#include <QUrlQuery>

namespace keplr {

namespace {

class ThumbResponse : public QQuickImageResponse, public QRunnable {
public:
    ThumbResponse(KeplrCoreHandle* core, QString id, QSize requestedSize)
        : m_core(core), m_id(std::move(id)), m_requestedSize(requestedSize) {
        setAutoDelete(false);
    }

    QQuickTextureFactory* textureFactory() const override {
        return QQuickTextureFactory::textureFactoryForImage(m_image);
    }

    void cancel() override { m_cancelled.store(true); }

    void run() override {
        if (m_cancelled.load() || !m_core) {
            emit finished();
            return;
        }

        const QUrl u(QStringLiteral("thumb://local?") + m_id.section(QLatin1Char('?'), 1));
        const QUrlQuery q(u);
        const QString source = QUrl::fromPercentEncoding(m_id.section(QLatin1Char('?'), 0, 0).toUtf8());
        const double ts = q.queryItemValue(QStringLiteral("t")).toDouble();

        QJsonObject args;
        args.insert(QStringLiteral("source"), source);
        args.insert(QStringLiteral("timestampSec"), ts);
        const QByteArray jsonArgs = QJsonDocument(args).toJson(QJsonDocument::Compact);

        char* raw = keplr_core_invoke(m_core, "thumbnail.get", jsonArgs.constData());
        if (raw && !m_cancelled.load()) {
            const QJsonDocument doc = QJsonDocument::fromJson(QByteArray(raw));
            keplr_free_string(raw);
            const QJsonObject obj = doc.object();
            if (obj.value(QStringLiteral("ok")).toBool()) {
                const QString path = obj.value(QStringLiteral("data")).toString();
                QImage img(path);
                if (!img.isNull()) {
                    if (m_requestedSize.isValid()) {
                        img = img.scaled(m_requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
                    }
                    m_image = img;
                }
            }
        } else if (raw) {
            keplr_free_string(raw);
        }

        emit finished();
    }

private:
    KeplrCoreHandle* m_core;
    QString m_id;
    QSize m_requestedSize;
    QImage m_image;
    std::atomic<bool> m_cancelled{false};
};

} // namespace

ThumbnailProvider::ThumbnailProvider(KeplrCoreHandle* core) : m_core(core) {
    m_pool.setMaxThreadCount(2);
}

QQuickImageResponse* ThumbnailProvider::requestImageResponse(const QString& id, const QSize& requestedSize) {
    auto* resp = new ThumbResponse(m_core, id, requestedSize);
    m_pool.start(resp);
    return resp;
}

} // namespace keplr
