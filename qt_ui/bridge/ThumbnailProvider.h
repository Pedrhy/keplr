#pragma once

#include <QQuickAsyncImageProvider>
#include <QThreadPool>

struct KeplrCoreHandle;

namespace keplr {

class ThumbnailProvider : public QQuickAsyncImageProvider {
public:
    explicit ThumbnailProvider(KeplrCoreHandle* core);
    QQuickImageResponse* requestImageResponse(const QString& id, const QSize& requestedSize) override;

private:
    KeplrCoreHandle* m_core;
    QThreadPool m_pool;
};

} // namespace keplr
