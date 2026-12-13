#pragma once

#include <QQuickFramebufferObject>
#include <mpv/client.h>
#include <mpv/render.h>
#include <mpv/render_gl.h>
#include "bridge/KeplrBackend.h"

namespace keplr {

/**
 * @brief Native Qt Quick OpenGL FBO video viewport backed directly by libmpv's
 * mpv_render_context API. Zero frame copies through JS/CPU; hardware-decoded frames
 * stay in GPU VRAM and composite at display refresh rate with QML overlays.
 */
class MpvVideoItem : public QQuickFramebufferObject {
    Q_OBJECT
    Q_PROPERTY(keplr::KeplrBackend* backend READ backend WRITE setBackend NOTIFY backendChanged)
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)

public:
    explicit MpvVideoItem(QQuickItem* parent = nullptr);
    ~MpvVideoItem() override;

    Renderer* createRenderer() const override;

    KeplrBackend* backend() const { return m_backend; }
    void setBackend(KeplrBackend* b);

    bool active() const { return m_active; }
    void setActive(bool on);

    mpv_handle* rawMpvHandle() const;

signals:
    void backendChanged();
    void activeChanged();

private:
    KeplrBackend* m_backend = nullptr;
    bool m_active = true;
};

} // namespace keplr
