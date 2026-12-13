#include "bridge/MpvVideoItem.h"
#include "bridge/KeplrBackend.h"

#include <QMetaObject>
#include <QMutex>
#include <QOpenGLContext>
#include <QOpenGLFramebufferObject>
#include <QQuickWindow>
#include <QSet>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

namespace keplr {

namespace {

QMutex s_renderHubMutex;
MpvVideoItem* s_currentOwner = nullptr;
QSet<MpvVideoItem*> s_liveItems;

void* getProcAddress(void* /*ctx*/, const char* name) {
    QOpenGLContext* glctx = QOpenGLContext::currentContext();
    if (!glctx) return nullptr;
    QFunctionPointer fn = glctx->getProcAddress(QByteArray(name));
    if (fn) return reinterpret_cast<void*>(fn);
#ifdef Q_OS_WIN
    static HMODULE opengl32 = GetModuleHandleW(L"opengl32.dll");
    if (opengl32) {
        return reinterpret_cast<void*>(GetProcAddress(opengl32, name));
    }
#endif
    return nullptr;
}

class MpvFboRenderer : public QQuickFramebufferObject::Renderer {
public:
    explicit MpvFboRenderer(MpvVideoItem* item) : m_item(item) {}

    ~MpvFboRenderer() override {
        destroyRenderContext();
    }

    void destroyRenderContext() {
        if (m_renderCtx) {
            mpv_render_context_set_update_callback(m_renderCtx, nullptr, nullptr);
            mpv_render_context_free(m_renderCtx);
            m_renderCtx = nullptr;
        }
    }

    QOpenGLFramebufferObject* createFramebufferObject(const QSize& size) override {
        QOpenGLFramebufferObjectFormat fmt;
        fmt.setAttachment(QOpenGLFramebufferObject::NoAttachment);
        return new QOpenGLFramebufferObject(size, fmt);
    }

    void synchronize(QQuickFramebufferObject* obj) override {
        auto* item = static_cast<MpvVideoItem*>(obj);
        m_item = item;
        m_active = item->active();
        m_mpv = item->rawMpvHandle();
        m_win = item->window();

        if (!m_active && m_renderCtx) {
            destroyRenderContext();
            QMutexLocker lock(&s_renderHubMutex);
            if (s_currentOwner == m_item) {
                s_currentOwner = nullptr;
            }
        }
    }

    void render() override {
        if (!m_active || !m_mpv) {
            return;
        }

        if (!m_renderCtx) {
            {
                QMutexLocker lock(&s_renderHubMutex);
                if (s_currentOwner && s_currentOwner != m_item) {
                    // Another viewport previously owned the context; yield cleanly.
                    return;
                }
                s_currentOwner = m_item;
            }

            mpv_opengl_init_params glInit{ &getProcAddress, nullptr };
            int adv = 1;
            mpv_render_param params[] = {
                { MPV_RENDER_PARAM_API_TYPE, const_cast<char*>(MPV_RENDER_API_TYPE_OPENGL) },
                { MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &glInit },
                { MPV_RENDER_PARAM_ADVANCED_CONTROL, &adv },
                { MPV_RENDER_PARAM_INVALID, nullptr }
            };
            if (mpv_render_context_create(&m_renderCtx, m_mpv, params) >= 0) {
                mpv_render_context_set_update_callback(m_renderCtx, &MpvFboRenderer::onMpvUpdate, m_item);
            } else {
                m_renderCtx = nullptr;
            }
        }

        if (!m_renderCtx) return;

        mpv_render_context_update(m_renderCtx);

        QOpenGLFramebufferObject* fbo = framebufferObject();
        if (!fbo) return;

        mpv_opengl_fbo mpvFbo{
            static_cast<int>(fbo->handle()),
            fbo->width(),
            fbo->height(),
            0
        };
        int flipY = 0; // QQuickFramebufferObject::setMirrorVertically(true) handles OpenGL Y-flip cleanly
        int block = 0;
        mpv_render_param rParams[] = {
            { MPV_RENDER_PARAM_OPENGL_FBO, &mpvFbo },
            { MPV_RENDER_PARAM_FLIP_Y, &flipY },
            { MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block },
            { MPV_RENDER_PARAM_INVALID, nullptr }
        };
        mpv_render_context_render(m_renderCtx, rParams);
    }

private:
    static void onMpvUpdate(void* ctx) {
        auto* item = static_cast<MpvVideoItem*>(ctx);
        if (!item) return;
        QMutexLocker lock(&s_renderHubMutex);
        if (!s_liveItems.contains(item)) return;
        QMetaObject::invokeMethod(item, &MpvVideoItem::update, Qt::QueuedConnection);
    }

    MpvVideoItem* m_item = nullptr;
    mpv_handle* m_mpv = nullptr;
    mpv_render_context* m_renderCtx = nullptr;
    QQuickWindow* m_win = nullptr;
    bool m_active = true;
};

} // namespace

MpvVideoItem::MpvVideoItem(QQuickItem* parent) : QQuickFramebufferObject(parent) {
    setTextureFollowsItemSize(true);
    setMirrorVertically(false);
    QMutexLocker lock(&s_renderHubMutex);
    s_liveItems.insert(this);
}

MpvVideoItem::~MpvVideoItem() {
    QMutexLocker lock(&s_renderHubMutex);
    s_liveItems.remove(this);
    if (s_currentOwner == this) {
        s_currentOwner = nullptr;
    }
}

QQuickFramebufferObject::Renderer* MpvVideoItem::createRenderer() const {
    return new MpvFboRenderer(const_cast<MpvVideoItem*>(this));
}

void MpvVideoItem::setBackend(KeplrBackend* b) {
    if (m_backend == b) return;
    m_backend = b;
    emit backendChanged();
    update();
}

void MpvVideoItem::setActive(bool on) {
    if (m_active == on) return;
    m_active = on;
    emit activeChanged();
    update();
}

mpv_handle* MpvVideoItem::rawMpvHandle() const {
    return m_backend ? static_cast<mpv_handle*>(m_backend->rawMpvHandle()) : nullptr;
}

} // namespace keplr
