#include "bridge/MpvVideoItem.h"
#include "bridge/NativeWindowFx.h"
#include "bridge/KeplrBackend.h"
#include "bridge/ThumbnailProvider.h"
#include "bridge/VirtualPlaylistModel.h"

#include <QApplication>
#include <QCoreApplication>
#include <QCursor>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QImage>
#include <QJsonDocument>
#include <QPointer>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlExtensionPlugin>
#include <QQuickItem>

Q_IMPORT_QML_PLUGIN(KeplrUIPlugin)
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSettings>
#include <QSurfaceFormat>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QThread>
#include <atomic>
#include <QTextStream>
#include <QtTest/QtTest>
#include <memory>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

static void collectVisualItems(QQuickItem* item, const QString& name, QList<QQuickItem*>& out) {
    if (!item) return;
    if (item->objectName() == name) {
        out.append(item);
    }
    for (QQuickItem* child : item->childItems()) {
        collectVisualItems(child, name, out);
    }
}

static QQuickItem* findItemByName(QObject* root, const QString& name) {
    if (!root) return nullptr;
    if (root->objectName() == name) {
        if (auto* item = qobject_cast<QQuickItem*>(root)) return item;
    }
    auto* rootWin = qobject_cast<QQuickWindow*>(root);
    QList<QQuickItem*> children;
    if (rootWin && rootWin->contentItem()) {
        collectVisualItems(rootWin->contentItem(), name, children);
    } else if (auto* rootItem = qobject_cast<QQuickItem*>(root)) {
        collectVisualItems(rootItem, name, children);
    }
    for (QQuickItem* it : root->findChildren<QQuickItem*>(name)) {
        if (!children.contains(it)) children.append(it);
    }
    for (QQuickItem* it : children) {
        if (it->isVisible() && it->width() > 0 && (!rootWin || it->window() == rootWin)) {
            return it;
        }
    }
    return children.isEmpty() ? nullptr : children.first();
}

static QObject* findObjectByName(QObject* root, const QString& name) {
    if (!root) return nullptr;
    if (root->objectName() == name) return root;
    return root->findChild<QObject*>(name);
}

class KeplrGuiTest : public QObject {
    Q_OBJECT

private:
    QTemporaryDir m_tempDataDir;
    std::unique_ptr<keplr::KeplrBackend> m_backend;
    std::unique_ptr<keplr::NativeWindowFx> m_windowFx;
    std::unique_ptr<QQmlApplicationEngine> m_engine;
    QQuickWindow* m_win = nullptr;
    QString m_mediaDir;
    QString m_video20s;
    QString m_shortA;
    QString m_shortB;
    QString m_shotsDir;

    template <typename Pred>
    bool waitUntil(Pred pred, int timeoutMs = 8000) {
        QElapsedTimer t;
        t.start();
        while (t.elapsed() < timeoutMs) {
            if (pred()) return true;
            QCoreApplication::processEvents(QEventLoop::AllEvents, 40);
            QTest::qWait(30);
        }
        return pred();
    }

    QPoint centerInWindow(QQuickItem* item) {
        const QPointF p = item->mapToScene(QPointF(item->width() * 0.5, item->height() * 0.5));
        return QPoint(qRound(p.x()), qRound(p.y()));
    }

    QPoint ratioPointInWindow(QQuickItem* item, double rx, double ry = 0.5) {
        const QPointF p = item->mapToScene(QPointF(item->width() * rx, item->height() * ry));
        return QPoint(qRound(p.x()), qRound(p.y()));
    }

private slots:
    void initTestCase() {
        QVERIFY(m_tempDataDir.isValid());
        qputenv("KEPLR_DATA_DIR", m_tempDataDir.path().toUtf8());

        const QString envMediaDir = qEnvironmentVariable("KEPLR_TEST_MEDIA_DIR");
        m_mediaDir = envMediaDir.isEmpty()
            ? (m_tempDataDir.path() + QStringLiteral("/test_media"))
            : envMediaDir;
        QDir().mkpath(m_mediaDir);
        m_video20s = m_mediaDir + QStringLiteral("/test_20s.mp4");
        m_shortA = m_mediaDir + QStringLiteral("/short_a.mp4");
        m_shortB = m_mediaDir + QStringLiteral("/short_b.mp4");

        auto ensureVideo = [](const QString& path, int seconds, int freq, const QString& size = QStringLiteral("1280x720")) {
            if (QFile::exists(path)) return true;
            const int rc = QProcess::execute(QStringLiteral("ffmpeg"), {
                QStringLiteral("-y"), QStringLiteral("-v"), QStringLiteral("error"),
                QStringLiteral("-f"), QStringLiteral("lavfi"),
                QStringLiteral("-i"), QStringLiteral("testsrc2=size=%1:rate=30:duration=%2").arg(size).arg(seconds),
                QStringLiteral("-f"), QStringLiteral("lavfi"),
                QStringLiteral("-i"), QStringLiteral("sine=frequency=%1:sample_rate=48000:duration=%2").arg(freq).arg(seconds),
                QStringLiteral("-c:v"), QStringLiteral("libx264"),
                QStringLiteral("-preset"), QStringLiteral("ultrafast"),
                QStringLiteral("-g"), QStringLiteral("15"),
                QStringLiteral("-pix_fmt"), QStringLiteral("yuv420p"),
                QStringLiteral("-c:a"), QStringLiteral("aac"),
                path
            });
            return rc == 0 && QFile::exists(path);
        };
        QVERIFY2(ensureVideo(m_video20s, 20, 440), "Failed to prepare test_20s.mp4 fixture");
        QVERIFY2(ensureVideo(m_shortA, 2, 523), "Failed to prepare short_a.mp4 fixture");
        QVERIFY2(ensureVideo(m_shortB, 2, 659), "Failed to prepare short_b.mp4 fixture");

        const QString extSrt = m_mediaDir + QStringLiteral("/external_test.srt");
        if (!QFile::exists(extSrt)) {
            QFile f(extSrt);
            if (f.open(QIODevice::WriteOnly | QIODevice::Text)) {
                QTextStream out(&f);
                out << "1\n00:00:00,000 --> 00:00:05,000\nKeplr external CC0 subtitle sample line.\n";
            }
        }
        QVERIFY(QFile::exists(extSrt));

        const QString mkvRaw = m_mediaDir + QStringLiteral("/[S1-19] MultiTrack Test #1.mkv");
        if (!QFile::exists(mkvRaw)) {
            const int rc = QProcess::execute(QStringLiteral("ffmpeg"), {
                QStringLiteral("-y"), QStringLiteral("-v"), QStringLiteral("error"),
                QStringLiteral("-f"), QStringLiteral("lavfi"), QStringLiteral("-i"), QStringLiteral("testsrc2=size=1280x720:rate=30:duration=5"),
                QStringLiteral("-f"), QStringLiteral("lavfi"), QStringLiteral("-i"), QStringLiteral("sine=frequency=440:sample_rate=48000:duration=5"),
                QStringLiteral("-f"), QStringLiteral("lavfi"), QStringLiteral("-i"), QStringLiteral("sine=frequency=660:sample_rate=48000:duration=5"),
                QStringLiteral("-i"), extSrt,
                QStringLiteral("-map"), QStringLiteral("0:v:0"),
                QStringLiteral("-map"), QStringLiteral("1:a:0"),
                QStringLiteral("-map"), QStringLiteral("2:a:0"),
                QStringLiteral("-map"), QStringLiteral("3:s:0"),
                QStringLiteral("-c:v"), QStringLiteral("libx264"),
                QStringLiteral("-preset"), QStringLiteral("ultrafast"),
                QStringLiteral("-g"), QStringLiteral("15"),
                QStringLiteral("-pix_fmt"), QStringLiteral("yuv420p"),
                QStringLiteral("-c:a"), QStringLiteral("aac"),
                QStringLiteral("-c:s"), QStringLiteral("srt"),
                mkvRaw
            });
            QVERIFY2(rc == 0 && QFile::exists(mkvRaw), "Failed to prepare multi-track MKV fixture");
        }

        const QString vid4k = m_mediaDir + QStringLiteral("/test_4k_highbitrate.mp4");
        QVERIFY2(ensureVideo(vid4k, 2, 330, QStringLiteral("3840x2160")), "Failed to prepare 4K fixture");

        const QString envShotsDir = qEnvironmentVariable("KEPLR_GUI_SHOTS_DIR");
        m_shotsDir = envShotsDir.isEmpty()
            ? (m_tempDataDir.path() + QStringLiteral("/screenshots"))
            : envShotsDir;
        QDir().mkpath(m_shotsDir);

        QQuickStyle::setStyle(QStringLiteral("Basic"));

        m_backend = std::make_unique<keplr::KeplrBackend>();
        QVERIFY(m_backend->initialize());
        m_windowFx = std::make_unique<keplr::NativeWindowFx>();

        qmlRegisterUncreatableType<keplr::KeplrBackend>("Keplr", 1, 0, "KeplrBackend", QStringLiteral("Singleton"));
        qmlRegisterUncreatableType<keplr::NativeWindowFx>("Keplr", 1, 0, "NativeWindowFx", QStringLiteral("Singleton"));
        qmlRegisterType<keplr::MpvVideoItem>("Keplr", 1, 0, "MpvVideoItem");
        qmlRegisterType<keplr::VirtualPlaylistModel>("Keplr", 1, 0, "VirtualPlaylistModel");

        m_engine = std::make_unique<QQmlApplicationEngine>();
        QList<QQmlError> qmlWarnings;
        connect(m_engine.get(), &QQmlApplicationEngine::warnings, this, [&qmlWarnings](const QList<QQmlError>& errs) {
            qmlWarnings.append(errs);
        });
        m_engine->addImageProvider(QStringLiteral("thumbnails"), new keplr::ThumbnailProvider(m_backend->coreHandle()));
        m_engine->rootContext()->setContextProperty(QStringLiteral("keplr"), m_backend.get());
        m_engine->rootContext()->setContextProperty(QStringLiteral("windowFx"), m_windowFx.get());

        m_engine->loadFromModule("KeplrUI", "Main");
        QVERIFY2(qmlWarnings.isEmpty(), qPrintable(qmlWarnings.isEmpty() ? QString() : qmlWarnings.first().toString()));
        QVERIFY(!m_engine->rootObjects().isEmpty());

        m_win = qobject_cast<QQuickWindow*>(m_engine->rootObjects().first());
        QVERIFY(m_win != nullptr);
        QVERIFY(QTest::qWaitForWindowExposed(m_win, 5000));
        QTest::qWait(250);
    }

    void cleanupTestCase() {
        if (m_backend) {
            m_backend->stop();
        }
        m_engine.reset();
        m_windowFx.reset();
        if (m_backend) {
            m_backend->shutdown();
            m_backend.reset();
        }
    }

    // Tests 1 & 2: Native standalone Qt/Rust launch, no localhost server, no WebView2/Edge
    void test01_nativeLaunchNoLocalhostNoWebView() {
        QVERIFY(m_win->isVisible());
        QCOMPARE(m_engine->baseUrl().scheme().isEmpty() || m_engine->baseUrl().scheme() != QStringLiteral("http"), true);
#ifdef Q_OS_WIN
        QCOMPARE(GetModuleHandleW(L"WebView2Loader.dll"), nullptr);
        QCOMPARE(GetModuleHandleW(L"mshtml.dll"), nullptr);
#endif
        QVERIFY(findItemByName(m_win, QStringLiteral("mainMpvView")) != nullptr);
        QVERIFY(m_win->flags().testFlag(Qt::FramelessWindowHint));

        QQuickItem* topBar = findItemByName(m_win, QStringLiteral("topBar"));
        QQuickItem* leftZone = findItemByName(m_win, QStringLiteral("leftHeaderZone"));
        QQuickItem* centerZone = findItemByName(m_win, QStringLiteral("centerHeaderZone"));
        QQuickItem* rightZone = findItemByName(m_win, QStringLiteral("rightHeaderZone"));
        QQuickItem* titleItem = findItemByName(m_win, QStringLiteral("headerMediaTitle"));
        QObject* modeCombo = findObjectByName(m_win, QStringLiteral("interfaceModeCombo"));
        QVERIFY(topBar && leftZone && centerZone && rightZone && titleItem && modeCombo);
        QCOMPARE(qRound(topBar->height()), 40);
        QCOMPARE(titleItem->property("text").toString(), QStringLiteral("KEPLR"));
        QCOMPARE(modeCombo->property("model").toStringList(), QStringList({QStringLiteral("Standard"), QStringLiteral("Minimal")}));
        QVERIFY(leftZone->x() + leftZone->width() < centerZone->x());
        QVERIFY(centerZone->x() + centerZone->width() < rightZone->x());
    }

    // Test 3: Right-click inside video opens KEPLR's own native QML context menu
    void test02_rightClickNativeContextMenu() {
        QQuickItem* videoMouse = findItemByName(m_win, QStringLiteral("videoMouse"));
        QVERIFY(videoMouse != nullptr);
        QObject* ctxMenu = findObjectByName(m_win, QStringLiteral("contextMenu"));
        QVERIFY(ctxMenu != nullptr);

        QTest::mouseClick(m_win, Qt::RightButton, Qt::NoModifier, centerInWindow(videoMouse));
        QVERIFY(waitUntil([&]() { return ctxMenu->property("opened").toBool(); }, 1500));

        QImage shot = m_win->grabWindow();
        QVERIFY(!shot.isNull());
        shot.save(m_shotsDir + QStringLiteral("/01_context_menu.png"));

        QMetaObject::invokeMethod(ctxMenu, "close");
        QVERIFY(waitUntil([&]() { return !ctxMenu->property("opened").toBool(); }, 1500));
    }

    // Checklist #6: Center empty-state buttons must receive left-clicks above videoMouse
    void test02b_emptyStateCenterButtonsClickable() {
        QObject* emptyCol = findObjectByName(m_win, QStringLiteral("emptyStateOverlay"));
        QQuickItem* videoMouse = findItemByName(m_win, QStringLiteral("videoMouse"));
        QQuickItem* openFileBtn = findItemByName(m_win, QStringLiteral("emptyOpenFileBtn"));
        QQuickItem* openUrlBtn = findItemByName(m_win, QStringLiteral("emptyOpenUrlBtn"));
        QQuickItem* libBtn = findItemByName(m_win, QStringLiteral("emptyLibraryBtn"));
        QVERIFY(emptyCol && videoMouse && openFileBtn && openUrlBtn && libBtn);
        QVERIFY(emptyCol->property("visible").toBool());
        QVERIFY(emptyCol->property("z").toDouble() > videoMouse->z());

        QWindow* urlWin = qobject_cast<QWindow*>(findObjectByName(m_win, QStringLiteral("openUrlDialog")));
        QWindow* libWin = qobject_cast<QWindow*>(findObjectByName(m_win, QStringLiteral("libraryWindow")));
        QVERIFY(urlWin && libWin);

        m_win->requestActivate();
        QTest::qWait(50);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(openUrlBtn));
        QVERIFY(waitUntil([&]() { return urlWin->isVisible(); }, 2000));
        urlWin->close();
        QVERIFY(waitUntil([&]() { return !urlWin->isVisible(); }, 1500));

        m_win->requestActivate();
        QVERIFY(waitUntil([&]() { return m_win->isActive(); }, 1500));
        QTest::qWait(120);
        const QPoint libPt = centerInWindow(libBtn);
        QTest::mouseMove(m_win, libPt);
        QTest::qWait(60);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, libPt);
        QVERIFY(waitUntil([&]() { return libWin->isVisible(); }, 2500));
        libWin->close();
        QVERIFY(waitUntil([&]() { return !libWin->isVisible(); }, 1500));
    }

    // Test 4 & 5 & 7: Local video playback via libmpv + Timeline seek while playing + drag without relative 10s bug
    void test03_localPlaybackAndTimelineSeekPlaying() {
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false); // keep docked bar visible for precise drag test
        QTest::qWait(100);

        m_backend->loadFile(m_video20s, QStringLiteral("KeplrTest20s"), 0.0);
        QVERIFY(waitUntil([&]() {
            const auto pb = m_backend->playback();
            return pb.value(QStringLiteral("hasMedia")).toBool()
                && pb.value(QStringLiteral("duration")).toDouble() >= 19.0
                && pb.value(QStringLiteral("playing")).toBool()
                && pb.value(QStringLiteral("position")).toDouble() > 0.25;
        }, 8000));

        // Ensure OpenGL FBO rendered real frames
        QTest::qWait(250);
        QImage shot = m_win->grabWindow();
        QVERIFY(!shot.isNull());
        shot.save(m_shotsDir + QStringLiteral("/02_standard_playing.png"));

        QQuickItem* timelineMouse = findItemByName(m_win, QStringLiteral("timelineMouseArea"));
        QVERIFY(timelineMouse != nullptr);
        QVERIFY(timelineMouse->isVisible());

        // Drag from 60% (~12.0s) to 72% (~14.4s) -> must NOT jump +10s relative from 0.4s
        const QPoint pPress = ratioPointInWindow(timelineMouse, 0.60, 0.5);
        const QPoint pDrag1 = ratioPointInWindow(timelineMouse, 0.66, 0.5);
        const QPoint pRel = ratioPointInWindow(timelineMouse, 0.72, 0.5);

        QTest::mousePress(m_win, Qt::LeftButton, Qt::NoModifier, pPress);
        QTest::qWait(40);
        QTest::mouseMove(m_win, pDrag1);
        QTest::qWait(60);
        QTest::mouseMove(m_win, pRel);
        QTest::qWait(40);
        QTest::mouseRelease(m_win, Qt::LeftButton, Qt::NoModifier, pRel);

        QVERIFY(waitUntil([&]() {
            const double pos = m_backend->playback().value(QStringLiteral("position")).toDouble();
            return pos >= 13.0 && pos <= 16.5;
        }, 3000));
    }

    // Test 6 & 7: Timeline seeking & dragging while paused
    void test04_timelineSeekWhilePaused() {
        m_backend->pause();
        QVERIFY(waitUntil([&]() {
            return !m_backend->playback().value(QStringLiteral("playing")).toBool();
        }, 2500));

        QQuickItem* timelineMouse = findItemByName(m_win, QStringLiteral("timelineMouseArea"));
        QVERIFY(timelineMouse != nullptr);

        // Seek backwards to 25% (~5.0s) while paused
        const QPoint pTarget = ratioPointInWindow(timelineMouse, 0.25, 0.5);
        qInfo() << "test04 before click: pos=" << m_backend->playback().value(QStringLiteral("position")).toDouble()
                << "dur=" << m_backend->playback().value(QStringLiteral("duration")).toDouble()
                << "enabled=" << timelineMouse->isEnabled()
                << "rect=" << timelineMouse->width() << "x" << timelineMouse->height()
                << "pTarget=" << pTarget;
        QTest::mouseMove(m_win, pTarget);
        QTest::qWait(40);
        QTest::mousePress(m_win, Qt::LeftButton, Qt::NoModifier, pTarget);
        QTest::qWait(40);
        QTest::mouseRelease(m_win, Qt::LeftButton, Qt::NoModifier, pTarget);

        const bool ok = waitUntil([&]() {
            const auto pb = m_backend->playback();
            const double pos = pb.value(QStringLiteral("position")).toDouble();
            return !pb.value(QStringLiteral("playing")).toBool() && pos >= 4.0 && pos <= 6.2;
        }, 3000);
        qInfo() << "test04 after click: pb=" << m_backend->playback();
        QVERIFY(ok);
    }

    // Tests 8 & 9: Playlist sidebar hideable & hidden playlist reserves zero empty screen space
    void test05_hideablePlaylistZeroReservedSpace() {
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        m_backend->setPlaylistVisible(false);
        QTest::qWait(150);

        QQuickItem* videoStage = findItemByName(m_win, QStringLiteral("videoStage"));
        QObject* drawerObj = findObjectByName(m_win, QStringLiteral("playlistDrawer"));
        auto* drawer = qobject_cast<QQuickItem*>(drawerObj);
        QVERIFY(videoStage != nullptr);
        QVERIFY(drawer != nullptr);

        QVERIFY(!drawer->isVisible());
        QCOMPARE(qRound(videoStage->width()), m_win->width());

        // Toggle visible via the transport playlist button
        QQuickItem* playlistBtn = findItemByName(m_win, QStringLiteral("playlistButton"));
        QVERIFY(playlistBtn != nullptr);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(playlistBtn));

        QVERIFY(waitUntil([&]() {
            return drawer->isVisible() && drawer->width() >= 200.0 && videoStage->width() < m_win->width() - 180.0;
        }, 2000));

        QImage shot = m_win->grabWindow();
        shot.save(m_shotsDir + QStringLiteral("/03_playlist_open.png"));

        // Hide again -> back to full width
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(playlistBtn));
        QVERIFY(waitUntil([&]() {
            return !drawer->isVisible() && qRound(videoStage->width()) == m_win->width();
        }, 2000));
    }

    // Tests 10 & 11: Fullscreen controls auto-hide while playing, remain visible when paused
    void test06_fullscreenAutoHideAndPausedPersistence() {
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), true);
        m_backend->setSetting(QStringLiteral("appearance.autoHideDelayMs"), 650);
        m_backend->play();
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("playing")).toBool();
        }, 2500));

        // Enter native Window.FullScreen expansion (covers full monitor while keeping d3d11-exclusive-fs=no)
        QMetaObject::invokeMethod(m_win, "enterFullscreen");
        QVERIFY(waitUntil([&]() {
            return m_win->property("isFullscreen").toBool()
                && m_win->visibility() == QWindow::FullScreen
                && m_win->geometry().contains(m_win->screen()->geometry())
                && m_win->height() == m_win->screen()->geometry().height() + 1;
        }, 3000));
        QTest::qWait(350);

        QObject* topBar = findObjectByName(m_win, QStringLiteral("topBar"));
        QObject* overlayTransport = findObjectByName(m_win, QStringLiteral("overlayTransport"));
        QObject* dockedTransport = findObjectByName(m_win, QStringLiteral("dockedTransport"));
        QObject* drawer = findObjectByName(m_win, QStringLiteral("playlistDrawer"));
        QVERIFY(topBar && overlayTransport && dockedTransport && drawer);

        QVERIFY(waitUntil([&]() { return !topBar->property("visible").toBool(); }, 1500));
        QVERIFY(!dockedTransport->property("visible").toBool());
        QVERIFY(!drawer->property("visible").toBool());

        // Move mouse inside video stage -> controls reveal
        QQuickItem* videoMouse = findItemByName(m_win, QStringLiteral("videoMouse"));
        QVERIFY(videoMouse != nullptr);
        QTest::mouseMove(m_win, ratioPointInWindow(videoMouse, 0.4, 0.4));
        QTest::mouseMove(m_win, ratioPointInWindow(videoMouse, 0.45, 0.45));
        QVERIFY(waitUntil([&]() { return overlayTransport->property("visible").toBool(); }, 1500));

        // Stop moving mouse and wait past autoHideDelayMs -> must auto-hide during playback!
        const bool hidOk = waitUntil([&]() { return !overlayTransport->property("visible").toBool(); }, 2500);
        if (!hidOk) {
            qInfo() << "test06 fail diag: vis=" << overlayTransport->property("visible").toBool()
                    << "op=" << overlayTransport->property("opacity").toDouble()
                    << "target=" << overlayTransport->property("targetOverlay").toBool()
                    << "revealed=" << m_win->property("controlsRevealed").toBool()
                    << "hovered=" << m_win->property("controlsHovered").toBool()
                    << "delay=" << m_win->property("autoHideDelayMs").toInt()
                    << "playing=" << m_backend->playback().value(QStringLiteral("playing")).toBool()
                    << "pos=" << m_backend->playback().value(QStringLiteral("position")).toDouble()
                    << "popupOpen=" << overlayTransport->property("popupMenuOpened").toBool();
            QMetaObject::invokeMethod(m_win, "exitFullscreen");
            QTest::qWait(250);
        }
        QVERIFY(hidOk);

        // Pause playback -> controls MUST reappear and stay visible!
        m_backend->pause();
        QVERIFY(waitUntil([&]() {
            return !m_backend->playback().value(QStringLiteral("playing")).toBool()
                && overlayTransport->property("visible").toBool();
        }, 2500));
        QTest::qWait(900); // stay past autoHideDelayMs
        QVERIFY2(overlayTransport->property("visible").toBool(), "Controls disappeared while paused!");

        QMetaObject::invokeMethod(m_win, "exitFullscreen");
        QVERIFY(waitUntil([&]() { return !m_win->property("isFullscreen").toBool(); }, 3000));
        QTest::qWait(350);
        qInfo() << "test06 end vis=" << m_win->visibility() << "geom=" << m_win->geometry();
    }

    // Tests 12, 13, 14: Repeat Off, Repeat All, Repeat One
    void test07_repeatOffAllOne() {
        // Create M3U playlist with shortA & shortB (2 seconds each)
        const QString m3uPath = m_tempDataDir.path() + QStringLiteral("/repeat_test.m3u");
        {
            QFile f(m3uPath);
            QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Text));
            QTextStream out(&f);
            out << "#EXTM3U\n#EXTINF:2,TrackA\n" << m_shortA << "\n#EXTINF:2,TrackB\n" << m_shortB << "\n";
        }
        m_backend->invoke(QStringLiteral("playlist.importFile"), {{QStringLiteral("filePath"), m3uPath}, {QStringLiteral("name"), QStringLiteral("RepeatTest")}});
        int plId = -1;
        QVERIFY(waitUntil([&]() {
            const auto pls = m_backend->invoke(QStringLiteral("playlist.list")).toList();
            for (const auto& v : pls) {
                const auto m = v.toMap();
                if (m.value(QStringLiteral("name")).toString() == QStringLiteral("RepeatTest")) {
                    plId = m.value(QStringLiteral("id")).toInt();
                    return m.value(QStringLiteral("itemCount")).toInt() == 2;
                }
            }
            return false;
        }, 5000));
        QVERIFY(plId > 0);

        // 1) Repeat Off on last track (Track B, index 1)
        m_backend->setRepeatMode(QStringLiteral("off"));
        QCOMPARE(m_backend->repeatMode(), QStringLiteral("off"));
        m_backend->setActiveQueue(plId, QString(), QStringLiteral("All"), false, false, QStringLiteral("position"), 1);
        m_backend->loadFile(m_shortB, QStringLiteral("TrackB"), 1.5);
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("currentPath")).toString().endsWith(QStringLiteral("short_b.mp4"));
        }, 5000));
        // Wait for EOF (~0.5s remaining)
        QTest::qWait(1200);
        QVERIFY(m_backend->playback().value(QStringLiteral("currentPath")).toString().endsWith(QStringLiteral("short_b.mp4")));
        QCOMPARE(m_backend->activeQueueIndex(), 1);
        QVERIFY(!m_backend->playback().value(QStringLiteral("playing")).toBool());

        // 2) Repeat All on last track (Track B) -> wraps around to Track A (index 0)
        m_backend->setRepeatMode(QStringLiteral("all"));
        QCOMPARE(m_backend->repeatMode(), QStringLiteral("all"));
        m_backend->loadFile(m_shortB, QStringLiteral("TrackB"), 1.5);
        QVERIFY(waitUntil([&]() {
            return m_backend->activeQueueIndex() == 0
                && m_backend->playback().value(QStringLiteral("currentPath")).toString().endsWith(QStringLiteral("short_a.mp4"));
        }, 6000));

        // 3) Repeat One on Track A -> stays on index 0 (short_a.mp4) and restarts near 0s cleanly!
        m_backend->setRepeatMode(QStringLiteral("one"));
        QCOMPARE(m_backend->repeatMode(), QStringLiteral("one"));
        m_backend->seekAbsolute(1.6);
        m_backend->play();
        QTest::qWait(900); // crosses 2.0s EOF and restarts at 0.0
        QCOMPARE(m_backend->activeQueueIndex(), 0);
        QVERIFY(m_backend->playback().value(QStringLiteral("currentPath")).toString().endsWith(QStringLiteral("short_a.mp4")));
        QVERIFY(m_backend->playback().value(QStringLiteral("position")).toDouble() < 1.4);
    }

    // Test 15: Video & Media Information accuracy from real libmpv properties
    void test08_videoInfoAccuracy() {
        m_backend->loadFile(m_video20s, QStringLiteral("KeplrTest20s"), 0.0);
        QVERIFY(waitUntil([&]() {
            const auto st = m_backend->stats();
            return st.value(QStringLiteral("videoWidth")).toInt() == 1280
                && st.value(QStringLiteral("videoHeight")).toInt() == 720
                && !st.value(QStringLiteral("videoCodec")).toString().isEmpty()
                && st.value(QStringLiteral("audioSampleRate")).toInt() > 0;
        }, 6000));

        const auto st = m_backend->stats();
        const QString vcodec = st.value(QStringLiteral("videoCodec")).toString();
        qInfo() << "test08 videoCodec=" << vcodec << "audioCodec=" << st.value(QStringLiteral("audioCodec")).toString()
                << "container=" << st.value(QStringLiteral("containerFormat")).toString();
        QCOMPARE(st.value(QStringLiteral("videoWidth")).toInt(), 1280);
        QCOMPARE(st.value(QStringLiteral("videoHeight")).toInt(), 720);
        QVERIFY(vcodec.contains(QStringLiteral("h264"), Qt::CaseInsensitive)
             || vcodec.contains(QStringLiteral("h.264"), Qt::CaseInsensitive)
             || vcodec.contains(QStringLiteral("avc"), Qt::CaseInsensitive));
        QVERIFY(qAbs(st.value(QStringLiteral("sourceFps")).toDouble() - 30.0) < 0.5);
        QVERIFY(st.value(QStringLiteral("audioCodec")).toString().contains(QStringLiteral("aac"), Qt::CaseInsensitive));
        QCOMPARE(st.value(QStringLiteral("audioSampleRate")).toInt(), 48000);
        QVERIFY(st.value(QStringLiteral("fileSizeBytes")).toLongLong() > 1000000);
        QVERIFY(!st.value(QStringLiteral("containerFormat")).toString().isEmpty());
    }

    // Test 16: Liquid Glass can be enabled and disabled dynamically & outer windowed corners mask cleanly to alpha=0
    void test09_liquidGlassToggle() {
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        m_backend->applyTheme(QStringLiteral("keplr-glass-dark"));
        QVERIFY(m_backend->theme().value(QStringLiteral("glassEnabled")).toBool());
        QVERIFY(!m_backend->theme().value(QStringLiteral("isLight")).toBool());
        QTest::qWait(260);
        const QImage glassShot = m_win->grabWindow();
        glassShot.save(m_shotsDir + QStringLiteral("/04_liquid_glass_dark.png"));
        const QColor topBarPx = glassShot.pixelColor(glassShot.width() / 2, 20);
        QVERIFY2(topBarPx.alpha() == 255 && (topBarPx.red() > 0 || topBarPx.green() > 0 || topBarPx.blue() > 0),
                 qPrintable(QStringLiteral("TopBar rendered blank/black: %1").arg(topBarPx.name(QColor::HexArgb))));
        const QColor botBarPx = glassShot.pixelColor(glassShot.width() / 2, glassShot.height() - 28);
        QVERIFY2(botBarPx.alpha() == 255 && (botBarPx.red() > 0 || botBarPx.green() > 0 || botBarPx.blue() > 0),
                 qPrintable(QStringLiteral("BottomBar rendered blank/black: %1").arg(botBarPx.name(QColor::HexArgb))));
        QCOMPARE(glassShot.pixelColor(0, 0).alpha(), 0);
        QCOMPARE(glassShot.pixelColor(glassShot.width() - 1, 0).alpha(), 0);
        QCOMPARE(glassShot.pixelColor(0, glassShot.height() - 1).alpha(), 0);
        QCOMPARE(glassShot.pixelColor(glassShot.width() - 1, glassShot.height() - 1).alpha(), 0);

        m_backend->applyTheme(QStringLiteral("keplr-glass-light"));
        QVERIFY(m_backend->theme().value(QStringLiteral("glassEnabled")).toBool());
        QVERIFY(m_backend->theme().value(QStringLiteral("isLight")).toBool());

        m_backend->applyTheme(QStringLiteral("keplr-dark"));
        QVERIFY(!m_backend->theme().value(QStringLiteral("glassEnabled")).toBool());
        QTest::qWait(120);
        const QImage darkShot = m_win->grabWindow();
        QCOMPARE(darkShot.pixelColor(0, 0).alpha(), 0);
        QCOMPARE(darkShot.pixelColor(darkShot.width() - 1, 0).alpha(), 0);
        QCOMPARE(darkShot.pixelColor(0, darkShot.height() - 1).alpha(), 0);
        QCOMPARE(darkShot.pixelColor(darkShot.width() - 1, darkShot.height() - 1).alpha(), 0);
    }

    // Tests 17 & 18: Two distinct Interface Modes (Standard vs Minimal) + Compact normalization + Frameless Maximize/Restore
    void test10_unifiedFramelessMinimalAndModeNormalization() {
        qInfo() << "test10 entry vis=" << m_win->visibility() << "geom=" << m_win->geometry() << "mode=" << m_backend->interfaceMode();
        QQuickItem* topBar = findItemByName(m_win, QStringLiteral("topBar"));
        QObject* minimalPill = findObjectByName(m_win, QStringLiteral("minimalTopPill"));
        QObject* drawer = findObjectByName(m_win, QStringLiteral("playlistDrawer"));
        QQuickItem* dragArea = findItemByName(m_win, QStringLiteral("headerDragArea"));
        QObject* maxIcon = findObjectByName(m_win, QStringLiteral("winMaxRestoreIcon"));
        QVERIFY(topBar && minimalPill && drawer && dragArea && maxIcon);

        // Minimal mode: unified topBar & playlist hidden; auto-hiding floating minimalTopPill when paused
        m_backend->setInterfaceMode(QStringLiteral("minimal"));
        m_backend->pause();
        QVERIFY(waitUntil([&]() {
            return !topBar->property("visible").toBool()
                && !drawer->property("visible").toBool()
                && minimalPill->property("visible").toBool();
        }, 1500));
        QTest::qWait(340);
        QCOMPARE(m_backend->interfaceMode(), QStringLiteral("minimal"));
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/06_minimal_mode.png"));

        // Any legacy "compact" value must normalize cleanly to "standard"
        m_backend->setSetting(QStringLiteral("appearance.interfaceMode"), QStringLiteral("compact"));
        QCOMPARE(m_backend->settings().value(QStringLiteral("appearance.interfaceMode")).toString(), QStringLiteral("standard"));
        m_backend->setInterfaceMode(QStringLiteral("compact"));
        const bool backToStd = waitUntil([&]() {
            return m_backend->interfaceMode() == QStringLiteral("standard")
                && topBar->property("visible").toBool();
        }, 2500);
        qInfo() << "test10 after compact->standard: backToStd=" << backToStd
                << "mode=" << m_backend->interfaceMode()
                << "topBarVis=" << topBar->property("visible").toBool()
                << "vis=" << m_win->visibility() << "geom=" << m_win->geometry();
        QVERIFY(backToStd);

        // Frameless header center empty-area double-click toggles Maximize/Restore & updates icon cleanly + corner radius
        m_win->requestActivate();
        QCoreApplication::processEvents();
        QCOMPARE(m_win->property("windowRadius").toInt(), 8);
        const QPoint centerEmpty(m_win->width() / 2 + 80, qRound(topBar->height() / 2));
        qInfo() << "test10 before dclick: active=" << m_win->isActive()
                << "vis=" << m_win->visibility() << "geom=" << m_win->geometry()
                << "centerEmpty=" << centerEmpty << "flags=" << m_win->flags();
        QCOMPARE(maxIcon->property("name").toString(), QStringLiteral("maximize"));
        QTest::mouseDClick(m_win, Qt::LeftButton, Qt::NoModifier, centerEmpty);
        QVERIFY(waitUntil([&]() {
            return m_win->visibility() == QWindow::Maximized
                && m_win->geometry() == m_win->screen()->availableGeometry()
                && m_win->property("windowRadius").toInt() == 0;
        }, 2500));
        QTest::qWait(220);
        qInfo() << "test10 after dclick: vis=" << m_win->visibility() << "geom=" << m_win->geometry()
                << "avail=" << m_win->screen()->availableGeometry()
                << "maxIcon=" << maxIcon->property("name").toString();
        QCOMPARE(maxIcon->property("name").toString(), QStringLiteral("restore"));
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/06b_maximized_corners.png"));

        // Maximized -> FullScreen -> exitFullscreen must restore Maximized cleanly
        QMetaObject::invokeMethod(m_win, "enterFullscreen");
        QVERIFY(waitUntil([&]() {
            return m_win->visibility() == QWindow::FullScreen
                && m_win->geometry().contains(m_win->screen()->geometry())
                && m_win->height() == m_win->screen()->geometry().height() + 1;
        }, 2500));
        QMetaObject::invokeMethod(m_win, "exitFullscreen");
        QVERIFY(waitUntil([&]() {
            return m_win->visibility() == QWindow::Maximized
                && m_win->geometry() == m_win->screen()->availableGeometry()
                && topBar->isVisible();
        }, 2500));
        QTest::qWait(320);
        m_win->requestActivate();
        QCoreApplication::processEvents();
        qInfo() << "test10 before second dclick: vis=" << m_win->visibility()
                << "topBarVis=" << topBar->isVisible() << "opacity=" << topBar->opacity()
                << "active=" << m_win->isActive() << "w=" << m_win->width();

        QTest::mouseDClick(m_win, Qt::LeftButton, Qt::NoModifier, QPoint(m_win->width() / 2 + 80, 20));
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::Windowed && m_win->property("windowRadius").toInt() == 8; }, 2500));
        QVERIFY(waitUntil([&]() { return m_win->size() == QSize(1280, 780); }, 2000));
        QVERIFY(waitUntil([&]() { return maxIcon->property("name").toString() == QStringLiteral("maximize"); }, 1500));
    }

    // Tests 19 & 20: Window resizing keeps OpenGL video rendering intact + smooth playback during FFmpeg/SQLite background work
    void test11_resizeAndBackgroundSmoothPlayback() {
        if (!m_backend->playback().value(QStringLiteral("hasMedia")).toBool()) {
            m_backend->loadFile(m_video20s, QStringLiteral("ResizeTest20s"), 0.0);
            QVERIFY(waitUntil([&]() {
                return m_backend->playback().value(QStringLiteral("hasMedia")).toBool()
                    && m_backend->playback().value(QStringLiteral("duration")).toDouble() >= 19.0;
            }, 8000));
        }
        m_backend->play();
        m_backend->seekAbsolute(1.0);
        QVERIFY(waitUntil([&]() { return m_backend->playback().value(QStringLiteral("playing")).toBool(); }, 2500));
        QTest::qWait(200);

        QQuickItem* mpvItem = findItemByName(m_win, QStringLiteral("mainMpvView"));
        QVERIFY(mpvItem != nullptr);

        // Resize across multiple aspect ratios
        m_win->resize(880, 520);
        QVERIFY(waitUntil([&]() { return m_win->size() == QSize(880, 520) && qRound(mpvItem->width()) >= 850; }, 2000));
        m_win->resize(1340, 810);
        QVERIFY(waitUntil([&]() { return m_win->size() == QSize(1340, 810) && qRound(mpvItem->width()) >= 1300; }, 2000));

        // Start a real background FFmpeg clip extraction while playback runs
        const QString clipOut = m_tempDataDir.path() + QStringLiteral("/bg_clip.mp4");
        const QVariantMap req{
            {QStringLiteral("mode"), QStringLiteral("localLosslessCopy")},
            {QStringLiteral("source"), m_video20s},
            {QStringLiteral("outputPath"), clipOut},
            {QStringLiteral("startSec"), 2.0},
            {QStringLiteral("endSec"), 5.5},
            {QStringLiteral("format"), QStringLiteral("mp4")},
            {QStringLiteral("videoCodec"), QStringLiteral("libx264")},
            {QStringLiteral("audioCodec"), QStringLiteral("aac")},
            {QStringLiteral("crf"), 18},
        };
        const QVariant jobId = m_backend->invoke(QStringLiteral("recording.startJob"), {{QStringLiteral("request"), req}});
        QVERIFY(jobId.toULongLong() > 0);

        const double posBefore = m_backend->playback().value(QStringLiteral("position")).toDouble();

        // Also run a large M3U playlist import asynchronously in background while playing
        const QString bigM3u = m_tempDataDir.path() + QStringLiteral("/bg_10k.m3u");
        {
            QFile f(bigM3u);
            QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Text));
            QTextStream out(&f);
            out << "#EXTM3U\n";
            for (int i = 0; i < 10000; ++i) {
                out << "#EXTINF:120,Channel " << i << "\nhttp://127.0.0.1/stream_" << i << ".ts\n";
            }
        }
        m_backend->invoke(QStringLiteral("playlist.importFile"), {{QStringLiteral("filePath"), bigM3u}});

        // Wait for background FFmpeg clip export AND ensure >= 800ms smooth playback elapsed
        QVERIFY(waitUntil([&]() {
            const auto jobs = m_backend->invoke(QStringLiteral("recording.listJobs")).toList();
            for (const auto& jv : jobs) {
                const auto jm = jv.toMap();
                if (jm.value(QStringLiteral("id")).toULongLong() == jobId.toULongLong()
                    && jm.value(QStringLiteral("status")).toString() == QStringLiteral("completed")) {
                    return true;
                }
            }
            return false;
        }, 12000));
        QTest::qWait(800);

        QVERIFY(QFile::exists(clipOut));
        QVERIFY(QFile(clipOut).size() > 10000);

        const double posAfter = m_backend->playback().value(QStringLiteral("position")).toDouble();
        qInfo() << "test11 posBefore=" << posBefore << "posAfter=" << posAfter;
        QVERIFY2(posAfter > posBefore + 0.5, "Playback stalled during background FFmpeg & 10k playlist work!");
    }

    // Section 1 & 7: URL decoding (%5BS1-19%5D), multi-audio MKV, external SRT, 4K high-bitrate, and 20 consecutive replacements
    void test12_consecutive20ReplacementsMultiAudioSub4K() {
        const QString mkvRaw = m_mediaDir + QStringLiteral("/[S1-19] MultiTrack Test #1.mkv");
        const QString extSrt = m_mediaDir + QStringLiteral("/external_test.srt");
        const QString vid4k = m_mediaDir + QStringLiteral("/test_4k_highbitrate.mp4");
        QVERIFY(QFile::exists(mkvRaw));
        QVERIFY(QFile::exists(extSrt));
        QVERIFY(QFile::exists(vid4k));

        // Simulate percent-encoded file:/// URI exactly as QML FileDialog emits for [S1-19] & #
        const QString encodedUri = QUrl::fromLocalFile(mkvRaw).toString(QUrl::FullyEncoded);
        QVERIFY(encodedUri.contains(QStringLiteral("%5BS1-19%5D")));
        m_backend->loadFile(encodedUri);

        QVERIFY(waitUntil([&]() {
            const auto pb = m_backend->playback();
            return pb.value(QStringLiteral("hasMedia")).toBool()
                && pb.value(QStringLiteral("duration")).toDouble() >= 4.5
                && pb.value(QStringLiteral("audioTracks")).toList().size() >= 2;
        }, 8000));

        const auto pbMkv = m_backend->playback();
        QVERIFY(!pbMkv.value(QStringLiteral("mediaTitle")).toString().contains(QStringLiteral("%5B")));
        QVERIFY(pbMkv.value(QStringLiteral("mediaTitle")).toString().contains(QStringLiteral("[S1-19]")));
        QVERIFY(!pbMkv.value(QStringLiteral("currentPath")).toString().contains(QStringLiteral("%5B")));
        QVERIFY(pbMkv.value(QStringLiteral("audioTracks")).toList().size() >= 2);

        // Switch audio track to #2 & load external SRT
        m_backend->invoke(QStringLiteral("playback.setAudioTrack"), {{QStringLiteral("id"), 2}});
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("activeAudioTrack")).toInt() == 2;
        }, 3000));
        m_backend->invoke(QStringLiteral("playback.addExternalSubtitle"), {{QStringLiteral("path"), extSrt}});
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("subtitleTracks")).toList().size() >= 2;
        }, 3000));

        // Load 4K high-bitrate clip
        m_backend->loadFile(vid4k);
        QVERIFY(waitUntil([&]() {
            return m_backend->stats().value(QStringLiteral("videoWidth")).toInt() == 3840
                && m_backend->playback().value(QStringLiteral("playing")).toBool();
        }, 8000));

        // Perform 20 consecutive rapid media replacements cycling across MP4, MKV, short clips, 4K
        const QStringList pool = { m_video20s, mkvRaw, m_shortA, m_shortB, vid4k };
        for (int i = 0; i < 20; ++i) {
            const QString& target = pool.at(i % pool.size());
            m_backend->loadFile(target);
            QTest::qWait(95);
        }
        // Final load must stabilize cleanly, update duration > 0, and play smoothly without stalling
        m_backend->loadFile(m_video20s);
        QVERIFY(waitUntil([&]() {
            const auto pb = m_backend->playback();
            return pb.value(QStringLiteral("hasMedia")).toBool()
                && pb.value(QStringLiteral("duration")).toDouble() >= 19.0
                && pb.value(QStringLiteral("playing")).toBool()
                && pb.value(QStringLiteral("position")).toDouble() > 0.2;
        }, 8000));
    }

    // Section 2, 3, 4 & 5: Left-anchored Hamburger Menu -> downward-right opening, unclipped Playback submenu, Liquid Glass contrast
    void test13_mainMenuPositionAndThemes() {
        m_backend->applyTheme(QStringLiteral("keplr-glass-dark"));
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        QTest::qWait(150);

        QQuickItem* menuBtn = findItemByName(m_win, QStringLiteral("mainMenuButton"));
        QObject* mainMenu = findObjectByName(m_win, QStringLiteral("mainAppMenu"));
        QVERIFY(menuBtn != nullptr);
        QVERIFY(mainMenu != nullptr);

        qInfo() << "test13 before click menuBtn: active=" << m_win->isActive()
                << "vis=" << m_win->visibility() << "mode=" << m_backend->interfaceMode()
                << "pt=" << centerInWindow(menuBtn) << "btnVisible=" << menuBtn->isVisible()
                << "btnEnabled=" << menuBtn->isEnabled() << "geom=" << m_win->geometry();
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(menuBtn));
        QVERIFY(waitUntil([&]() { return mainMenu->property("opened").toBool(); }, 1500));

        const double menuX = mainMenu->property("x").toDouble();
        const double menuW = mainMenu->property("width").toDouble();
        const double menuH = mainMenu->property("height").toDouble();
        const double btnX = menuBtn->mapToScene(QPointF(0, 0)).x();
        qInfo() << "test13 mainMenu x=" << menuX << "w=" << menuW << "h=" << menuH << "btnX=" << btnX << "winW=" << m_win->width();
        // Hamburger is on the left zone -> opens downward-right cleanly aligned near menuBtn with full height
        QVERIFY2(menuX >= btnX - 8.0 && menuX < m_win->width() * 0.35, "Main menu should open downward-right from left hamburger!");
        QVERIFY(menuX + menuW <= m_win->width());
        QVERIFY2(menuH >= 200.0, "Main menu height collapsed!");

        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/05_main_app_menu.png"));

        // Open nested Playback submenu & verify top item Play/Pause is unclipped + no Toggle A-B Loop
        const QList<QObject*> subMenus = mainMenu->findChildren<QObject*>();
        QObject* playbackSub = nullptr;
        for (QObject* o : subMenus) {
            if (o->property("title").toString() == QStringLiteral("Playback")) {
                playbackSub = o;
                break;
            }
        }
        QVERIFY(playbackSub != nullptr);
        QVariant abItemFound = false;
        QString firstText;
        const auto items = playbackSub->findChildren<QObject*>();
        for (QObject* o : items) {
            const QString t = o->property("text").toString();
            if (!t.isEmpty() && firstText.isEmpty()) firstText = t;
            if (t.contains(QStringLiteral("A-B"), Qt::CaseInsensitive)) abItemFound = true;
        }
        QVERIFY(firstText == QStringLiteral("Play") || firstText == QStringLiteral("Pause"));
        QVERIFY(!abItemFound.toBool());

        playbackSub->setProperty("x", menuX + menuW - 6.0);
        playbackSub->setProperty("y", 112.0);
        QMetaObject::invokeMethod(playbackSub, "open");
        QVERIFY(waitUntil([&]() { return playbackSub->property("opened").toBool(); }, 1500));
        QTest::qWait(140);
        QVERIFY2(playbackSub->property("height").toDouble() >= 150.0, "Playback submenu height collapsed!");
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/05b_playback_submenu.png"));
        QMetaObject::invokeMethod(playbackSub, "close");

        QMetaObject::invokeMethod(mainMenu, "close");
        QVERIFY(waitUntil([&]() { return !mainMenu->property("opened").toBool(); }, 1500));

        // Test all theme presets + custom accent + blur update
        m_backend->applyTheme(QStringLiteral("keplr-dark"));
        QVERIFY(!m_backend->theme().value(QStringLiteral("glassEnabled")).toBool());
        QCOMPARE(m_backend->theme().value(QStringLiteral("bgBase")).toString(), QStringLiteral("#111214"));
        QCOMPARE(m_backend->theme().value(QStringLiteral("bgElevated")).toString(), QStringLiteral("#18191C"));
        QCOMPARE(m_backend->theme().value(QStringLiteral("bgSurface")).toString(), QStringLiteral("#202226"));
        QCOMPARE(m_backend->theme().value(QStringLiteral("accentPrimary")).toString(), QStringLiteral("#3B82F6"));
        QVERIFY(m_backend->theme().value(QStringLiteral("accentSecondary")).toString() != QStringLiteral("#8B5CF6"));
        QTest::qWait(160);
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/08a_neutral_dark.png"));

        m_backend->applyTheme(QStringLiteral("keplr-light"));
        QVERIFY(m_backend->theme().value(QStringLiteral("isLight")).toBool());
        m_backend->applyTheme(QStringLiteral("keplr-oled"));
        QCOMPARE(m_backend->theme().value(QStringLiteral("bgBase")).toString(), QStringLiteral("#000000"));
        m_backend->applyTheme(QStringLiteral("keplr-glass-light"));
        QVERIFY(m_backend->theme().value(QStringLiteral("glassEnabled")).toBool());
        QVERIFY(m_backend->theme().value(QStringLiteral("isLight")).toBool());
        QCOMPARE(qRound(m_backend->theme().value(QStringLiteral("transparencyPercent")).toDouble()), 62);
        QVERIFY(qAbs(m_backend->theme().value(QStringLiteral("panelOpacity")).toDouble() - 0.38) < 0.01);
        QTest::qWait(220);
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/08_liquid_glass_light.png"));

        QObject* settingsObj = findObjectByName(m_win, QStringLiteral("settingsWindow"));
        auto* settingsWin = qobject_cast<QQuickWindow*>(settingsObj);
        QVERIFY(settingsWin != nullptr);
        settingsWin->setProperty("currentTab", 0);
        QMetaObject::invokeMethod(settingsWin, "show");
        QVERIFY(waitUntil([&]() { return settingsWin->isVisible(); }, 1500));
        QTest::qWait(180);
        {
            QQuickItem* lgBtn = findItemByName(settingsWin, QStringLiteral("liquidGlassThemeBtn"));
            QVERIFY(lgBtn != nullptr);
            bool foundLgDark = false, foundLgLight = false, foundDarkGlass = false, foundLightGlass = false, foundOldToggle = false;
            QQuickItem* darkGlassItem = nullptr;
            QList<QQuickItem*> stack{ settingsWin->contentItem() };
            while (!stack.isEmpty()) {
                QQuickItem* it = stack.takeLast();
                if (!it) continue;
                const QString txt = it->property("text").toString();
                if (txt == QStringLiteral("Liquid Glass Dark")) foundLgDark = true;
                if (txt == QStringLiteral("Liquid Glass Light")) foundLgLight = true;
                if (txt == QStringLiteral("Enable Liquid Glass Translucent Blur")) foundOldToggle = true;
                if (txt == QStringLiteral("Dark Glass")) { foundDarkGlass = true; darkGlassItem = it; }
                if (txt == QStringLiteral("Light Glass")) foundLightGlass = true;
                for (QQuickItem* ch : it->childItems()) stack.append(ch);
            }
            QVERIFY(!foundLgDark && !foundLgLight && !foundOldToggle);
            QVERIFY(foundDarkGlass && foundLightGlass && darkGlassItem && darkGlassItem->isVisible());
            // Liquid Glass Settings keeps richer translucency while respecting hard readability floor (window alpha >= 64 -> ~60% combined panel opacity)
            QVERIFY2(settingsWin->color().alpha() >= 64 && settingsWin->color().alpha() < 200,
                     qPrintable(QStringLiteral("Expected Settings translucency within floor, got alpha=%1").arg(settingsWin->color().alpha())));
            // Dark Glass & Light Glass hide when non-glass theme is active and Settings turns opaque
            m_backend->applyTheme(QStringLiteral("keplr-dark"));
            QVERIFY(waitUntil([&]() { return !darkGlassItem->isVisible() && settingsWin->color().alpha() == 255; }, 1000));
            m_backend->applyTheme(QStringLiteral("keplr-glass-light"));
            QVERIFY(waitUntil([&]() { return darkGlassItem->isVisible() && settingsWin->color().alpha() >= 64 && settingsWin->color().alpha() < 200; }, 1000));
        }
        settingsWin->grabWindow().save(m_shotsDir + QStringLiteral("/13_settings_glass_light.png"));
        settingsWin->close();
        QTest::qWait(100);

        QVariantMap customGlass = m_backend->theme();
        customGlass[QStringLiteral("accentPrimary")] = QStringLiteral("#EC4899");
        customGlass[QStringLiteral("blurIntensity")] = 36;
        m_backend->updateTheme(customGlass);
        QCOMPARE(m_backend->theme().value(QStringLiteral("accentPrimary")).toString(), QStringLiteral("#EC4899"));

        m_backend->applyTheme(QStringLiteral("keplr-glass-dark"));
        QCOMPARE(qRound(m_backend->theme().value(QStringLiteral("transparencyPercent")).toDouble()), 62);
        QVERIFY(qAbs(m_backend->theme().value(QStringLiteral("panelOpacity")).toDouble() - 0.38) < 0.01);
        QTest::qWait(150);

        // Open top-left mode selector popup to verify centered "Standard" & "Minimal" items
        if (QQuickItem* modeCombo = findItemByName(m_win, QStringLiteral("interfaceModeCombo"))) {
            if (QObject* modePopup = modeCombo->property("popup").value<QObject*>()) {
                QMetaObject::invokeMethod(modePopup, "open");
                QVERIFY(waitUntil([&]() { return modePopup->property("opened").toBool(); }, 1000));
                QTest::qWait(120);
                m_win->grabWindow().save(m_shotsDir + QStringLiteral("/05c_mode_dropdown_centered.png"));
                QMetaObject::invokeMethod(modePopup, "close");
            }
        }

        QMetaObject::invokeMethod(settingsWin, "show");
        QVERIFY(waitUntil([&]() { return settingsWin->isVisible(); }, 1500));
        QTest::qWait(180);
        settingsWin->grabWindow().save(m_shotsDir + QStringLiteral("/12_settings_glass.png"));
        settingsWin->close();
        QTest::qWait(100);
    }

    // Section 6 & 9: Restored Audio / Subtitle / Video toolbar popup controls
    void test14_audioSubVideoToolbarControls() {
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        QTest::qWait(150);

        QQuickItem* dockedBar = findItemByName(m_win, QStringLiteral("dockedTransport"));
        QVERIFY(dockedBar != nullptr);
        QQuickItem* audioBtn = findItemByName(dockedBar, QStringLiteral("audioMenuButton"));
        QQuickItem* subBtn = findItemByName(dockedBar, QStringLiteral("subMenuButton"));
        QQuickItem* videoBtn = findItemByName(dockedBar, QStringLiteral("videoMenuButton"));
        QObject* audioPopup = findObjectByName(dockedBar, QStringLiteral("toolbarAudioMenu"));
        QObject* subPopup = findObjectByName(dockedBar, QStringLiteral("toolbarSubMenu"));
        QObject* videoPopup = findObjectByName(dockedBar, QStringLiteral("toolbarVideoMenu"));
        QVERIFY(audioBtn && subBtn && videoBtn && audioPopup && subPopup && videoPopup);

        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(audioBtn));
        QVERIFY(waitUntil([&]() { return audioPopup->property("opened").toBool(); }, 1500));
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/09_toolbar_audio_popup.png"));
        QMetaObject::invokeMethod(audioPopup, "close");

        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(subBtn));
        QVERIFY(waitUntil([&]() { return subPopup->property("opened").toBool(); }, 1500));
        {
            // Verify ONLY a single checkable "Show Subtitles" item (no "Hide Subtitles")
            QObject* showSubItem = nullptr;
            bool foundHideSub = false;
            for (QObject* obj : subPopup->findChildren<QObject*>()) {
                const QVariant tv = obj->property("text");
                if (!tv.isValid()) continue;
                const QString t = tv.toString();
                if (t == QStringLiteral("Hide Subtitles")) foundHideSub = true;
                if (t == QStringLiteral("Show Subtitles") && obj->property("checkable").isValid()) {
                    showSubItem = obj;
                }
            }
            QVERIFY(!foundHideSub);
            QVERIFY(showSubItem != nullptr);
            QVERIFY(showSubItem->property("checkable").toBool());
            const bool initChecked = showSubItem->property("checked").toBool();
            m_backend->invoke(QStringLiteral("playback.setSubtitlesVisible"), {{QStringLiteral("visible"), !initChecked}});
            QVERIFY(waitUntil([&]() { return showSubItem->property("checked").toBool() == !initChecked; }, 1200));
            m_backend->invoke(QStringLiteral("playback.setSubtitlesVisible"), {{QStringLiteral("visible"), true}});
            QVERIFY(waitUntil([&]() { return showSubItem->property("checked").toBool(); }, 1200));
        }
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/09b_toolbar_sub_popup.png"));
        QMetaObject::invokeMethod(subPopup, "close");

        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(videoBtn));
        QVERIFY(waitUntil([&]() { return videoPopup->property("opened").toBool(); }, 1500));
        QMetaObject::invokeMethod(videoPopup, "close");
    }

    // Checklist #1: Universal SRT/ASS subtitle sizing (42px, 1.0x scale, sub-ass-override=force) + HDR passthrough + floating bar margin lift
    void test15_subtitlesScaleAndTransparencyFormula() {
        if (!m_backend->playback().value(QStringLiteral("hasMedia")).toBool()) {
            m_backend->loadFile(m_video20s, QStringLiteral("KeplrTest20s"), 0.0);
            QVERIFY(waitUntil([&]() {
                const auto pb = m_backend->playback();
                return pb.value(QStringLiteral("hasMedia")).toBool() && pb.value(QStringLiteral("duration")).toDouble() >= 19.0;
            }, 6000));
            QTest::qWait(250);
        }
        const QString srtPath = m_tempDataDir.path() + QStringLiteral("/apostrophe_utf8.srt");
        {
            QFile f(srtPath);
            QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Text));
            QTextStream ts(&f);
            ts << "1\n00:00:00,000 --> 00:00:12,000\nWe weren't ready — universal 42px 1.0x SRT subtitle test!\n";
        }
        m_backend->applyTheme(QStringLiteral("keplr-glass-dark"));
        QTest::mouseMove(m_win, QPoint(12, 50));
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        m_backend->setSetting(QStringLiteral("subtitles.scalePercent"), 100);
        m_backend->setSetting(QStringLiteral("subtitles.fontSize"), 42);
        m_backend->setSetting(QStringLiteral("subtitles.assOverride"), QStringLiteral("strip"));
        m_backend->seekAbsolute(1.5);
        m_backend->play();
        m_backend->invoke(QStringLiteral("playback.addExternalSubtitle"), {{QStringLiteral("path"), srtPath}});
        QTest::qWait(280);
        const double mpvScale100 = m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}}).toDouble();
        QVERIFY2(qAbs(mpvScale100 - 1.0) < 0.05, qPrintable(QStringLiteral("Expected sub-scale ~1.0 at 100%, got %1").arg(mpvScale100)));
        const int mpvFontSize = qRound(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-font-size")}}).toDouble());
        QCOMPARE(mpvFontSize, 42);
        const QString mpvFont = m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-font")}}).toString();
        QCOMPARE(mpvFont, QStringLiteral("Segoe UI"));
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale-by-window")}}).toString(), QStringLiteral("yes"));
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-ass-scale-with-window")}}).toString(), QStringLiteral("no"));
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-ass-override")}}).toString(), QStringLiteral("strip"));
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("d3d11-exclusive-fs")}}).toString(), QStringLiteral("no"));
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/11_subtitles_utf8.png"));

        // Verify oversized anime ASS (Fontsize=96 + inline {\fs92\fscx140\fscy140}) normalizes cleanly to 42px via sub-ass-override="strip"
        const QString assPath = m_tempDataDir.path() + QStringLiteral("/anime_oversized_test.ass");
        {
            QFile f(assPath);
            QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Text));
            QTextStream ts(&f);
            ts << "[Script Info]\nScriptType: v4.00+\nPlayResX: 1280\nPlayResY: 720\n\n"
               << "[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n"
               << "Style: Default,Arial,96,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,0,2,20,20,24,1\n\n"
               << "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
               << "Dialogue: 0,0:00:00.00,0:00:12.00,Default,,0,0,0,,{\\fs92\\fscx140\\fscy140}Anime inline ASS 96px -> stripped 42px matched!\n";
        }
        m_backend->invoke(QStringLiteral("playback.addExternalSubtitle"), {{QStringLiteral("path"), assPath}});
        QTest::qWait(240);
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/11b_subtitles_ass.png"));

        // Verify Base Font Size setting live-updates libmpv while playing an anime ASS track
        m_backend->setSetting(QStringLiteral("subtitles.fontSize"), 32);
        QTest::qWait(80);
        QCOMPARE(qRound(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-font-size")}}).toDouble()), 32);
        m_backend->setSetting(QStringLiteral("subtitles.fontSize"), 42);
        QTest::qWait(80);

        // Verify floating glass bottom bar lifts sub-margin-y so subtitles never collide behind glass bar
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), true);
        m_backend->pause();
        QQuickItem* overlayBar = findItemByName(m_win, QStringLiteral("overlayTransport"));
        QVERIFY(overlayBar != nullptr);
        QVERIFY(waitUntil([&]() { return overlayBar->isVisible(); }, 1500));
        QVERIFY(waitUntil([&]() {
            return qRound(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-pos")}}).toDouble()) == 85;
        }, 1500));
        QTest::qWait(320);
        const QImage barShot = m_win->grabWindow();
        barShot.save(m_shotsDir + QStringLiteral("/11c_floating_glass_bar_subtitles.png"));
        const QColor videoCenter = barShot.pixelColor(barShot.width() / 2, barShot.height() / 2);
        QVERIFY2(videoCenter.alpha() == 255 && (videoCenter.red() > 0 || videoCenter.green() > 0 || videoCenter.blue() > 0),
                 qPrintable(QStringLiteral("Video viewport rendered blank/black: %1").arg(videoCenter.name(QColor::HexArgb))));
        // Verify floating bar top-left rounded corner pixel (x=12, y=height-88) shows unclipped video, not sharp blur edge
        const QPoint barCornerPt(qRound(overlayBar->mapToScene(QPointF(0, 0)).x()), qRound(overlayBar->mapToScene(QPointF(0, 0)).y()));
        const QColor barInner = barShot.pixelColor(barShot.width() / 2, barCornerPt.y() + 20);
        QVERIFY2(barInner.alpha() == 255 && (barInner.red() > 0 || barInner.green() > 0 || barInner.blue() > 0),
                 qPrintable(QStringLiteral("Floating bar rendered blank/black: %1").arg(barInner.name(QColor::HexArgb))));
        const QColor outsideAbove = barShot.pixelColor(barCornerPt.x(), barCornerPt.y() - 2);
        const QColor cornerOuter = barShot.pixelColor(barCornerPt.x(), barCornerPt.y());
        QVERIFY2(qAbs(cornerOuter.red() - outsideAbove.red()) <= 15 && qAbs(cornerOuter.green() - outsideAbove.green()) <= 15 && qAbs(cornerOuter.blue() - outsideAbove.blue()) <= 15,
                 qPrintable(QStringLiteral("Sharp corner leak at overlayTransport top-left: corner=%1 above=%2").arg(cornerOuter.name(), outsideAbove.name())));
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        QVERIFY(waitUntil([&]() {
            return qRound(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-pos")}}).toDouble()) == 100;
        }, 1500));
        m_backend->play();

        // Verify defensive libmpv runtime normalization & clamping ([0.5, 2.0] scale, [24, 64] font size)
        m_backend->invoke(QStringLiteral("playback.setMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}, {QStringLiteral("value"), QStringLiteral("100")}});
        const double guardRaw100 = m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}}).toDouble();
        QVERIFY2(qAbs(guardRaw100 - 1.0) < 0.05, qPrintable(QStringLiteral("Expected sub-scale normalized 100 -> 1.0, got %1").arg(guardRaw100)));

        m_backend->invoke(QStringLiteral("playback.setMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}, {QStringLiteral("value"), QStringLiteral("2.8")}});
        const double guardClampMax = m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}}).toDouble();
        QVERIFY2(guardClampMax <= 2.01, qPrintable(QStringLiteral("Expected sub-scale clamped <= 2.0, got %1").arg(guardClampMax)));

        m_backend->invoke(QStringLiteral("playback.setMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}, {QStringLiteral("value"), QStringLiteral("0.1")}});
        const double guardClampMin = m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}}).toDouble();
        QVERIFY2(guardClampMin >= 0.49, qPrintable(QStringLiteral("Expected sub-scale clamped >= 0.5, got %1").arg(guardClampMin)));

        m_backend->invoke(QStringLiteral("playback.setMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-font-size")}, {QStringLiteral("value"), QStringLiteral("180")}});
        const int fontClampMax = qRound(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-font-size")}}).toDouble());
        QCOMPARE(fontClampMax, 64);

        m_backend->invoke(QStringLiteral("playback.setMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-font-size")}, {QStringLiteral("value"), QStringLiteral("6")}});
        const int fontClampMin = qRound(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-font-size")}}).toDouble());
        QCOMPARE(fontClampMin, 24);

        m_backend->setSetting(QStringLiteral("subtitles.fontSize"), 42);
        m_backend->setSetting(QStringLiteral("subtitles.scalePercent"), 200);
        QTest::qWait(100);
        const double mpvScale200 = m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("sub-scale")}}).toDouble();
        QVERIFY2(qAbs(mpvScale200 - 2.0) < 0.05, qPrintable(QStringLiteral("Expected sub-scale ~2.0 at 200%, got %1").arg(mpvScale200)));
        m_backend->setSetting(QStringLiteral("subtitles.scalePercent"), 100);

        // Verify HDR anti-overbrightening defaults & HDR Passthrough setting
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("target-colorspace-hint")}}).toString(), QStringLiteral("no"));
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("tone-mapping")}}).toString(), QStringLiteral("spline"));
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("hdr-compute-peak")}}).toString(), QStringLiteral("auto"));
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("gamut-mapping-mode")}}).toString(), QStringLiteral("perceptual"));
        m_backend->setSetting(QStringLiteral("video.hdrPassthrough"), true);
        QTest::qWait(80);
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("target-colorspace-hint")}}).toString(), QStringLiteral("yes"));
        m_backend->setSetting(QStringLiteral("video.hdrPassthrough"), false);
        QTest::qWait(80);
        QCOMPARE(m_backend->invoke(QStringLiteral("playback.getMpvProperty"), {{QStringLiteral("name"), QStringLiteral("target-colorspace-hint")}}).toString(), QStringLiteral("no"));

        // Verify fixed Transparency slider math: 0% -> 1.0 opaque, 62% -> 0.38 default glass, 100% -> 0.15 clamped
        m_backend->applyTheme(QStringLiteral("keplr-glass-dark"));
        QVariantMap t0 = m_backend->theme();
        t0[QStringLiteral("transparencyPercent")] = 0;
        m_backend->updateTheme(t0);
        QVERIFY(qAbs(m_backend->theme().value(QStringLiteral("panelOpacity")).toDouble() - 1.0) < 0.005);

        QVariantMap t100 = m_backend->theme();
        t100[QStringLiteral("transparencyPercent")] = 100;
        m_backend->updateTheme(t100);
        QVERIFY(qAbs(m_backend->theme().value(QStringLiteral("panelOpacity")).toDouble() - 0.15) < 0.005);

        QVariantMap t62 = m_backend->theme();
        t62[QStringLiteral("transparencyPercent")] = 62;
        m_backend->updateTheme(t62);
        QVERIFY(qAbs(m_backend->theme().value(QStringLiteral("panelOpacity")).toDouble() - 0.38) < 0.005);
    }

    // Checklist #5 & #7: Reactive fullscreen icon, in-window PiP 480x270 + restore, and customizable seekStepSeconds
    void test16_fullscreenIconPipAndCustomSeekStep() {
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        QTest::qWait(180);

        m_backend->loadFile(m_video20s, QStringLiteral("SeekTest20s"), 0.0);
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("playing")).toBool()
                && m_backend->playback().value(QStringLiteral("duration")).toDouble() >= 19.0;
        }, 8000));

        QQuickItem* dockedBar = findItemByName(m_win, QStringLiteral("dockedTransport"));
        QQuickItem* fsBtn = findItemByName(dockedBar, QStringLiteral("fullscreenButton"));
        QQuickItem* fwdBtn = findItemByName(dockedBar, QStringLiteral("seekFwdButton"));
        QQuickItem* backBtn = findItemByName(dockedBar, QStringLiteral("seekBackButton"));
        QVERIFY(dockedBar && fsBtn && fwdBtn && backBtn);

        // 1. Seek step default 5s -> forward + backward
        QCOMPARE(m_backend->seekStepSeconds(), 5);
        m_backend->pause();
        m_backend->seekAbsolute(2.0);
        QTest::qWait(180);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(fwdBtn));
        QVERIFY(waitUntil([&]() { return m_backend->playback().value(QStringLiteral("position")).toDouble() >= 6.0; }, 2500));

        // Change seek step to 10s -> tooltip + seek jump by 10s
        m_backend->setSetting(QStringLiteral("playback.seekStepSeconds"), 10);
        QTest::qWait(80);
        QCOMPARE(m_backend->seekStepSeconds(), 10);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(fwdBtn));
        QVERIFY(waitUntil([&]() { return m_backend->playback().value(QStringLiteral("position")).toDouble() >= 15.5; }, 2500));
        m_backend->setSetting(QStringLiteral("playback.seekStepSeconds"), 5);

        // 2. Real Window.FullScreen expansion (click fullscreen button -> F11 -> F shortcut -> double-click video)
        QQuickItem* dockedFsIcon = findItemByName(dockedBar, QStringLiteral("fullscreenIcon"));
        QVERIFY(dockedFsIcon && dockedFsIcon->property("name").toString() == QStringLiteral("fullscreen"));
        const QSize preFsSize = m_win->size();
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(fsBtn));
        QVERIFY(waitUntil([&]() {
            return m_win->property("isFullscreen").toBool()
                && m_win->visibility() == QWindow::FullScreen
                && m_win->geometry().contains(m_win->screen()->geometry())
                && m_win->property("windowRadius").toInt() == 0;
        }, 3000));
        QQuickItem* overlayBar = findItemByName(m_win, QStringLiteral("overlayTransport"));
        QQuickItem* overlayFsIcon = overlayBar ? findItemByName(overlayBar, QStringLiteral("fullscreenIcon")) : nullptr;
        QVERIFY(overlayBar && overlayBar->property("isFullscreen").toBool());
        QVERIFY(overlayFsIcon && overlayFsIcon->property("name").toString() == QStringLiteral("fullscreenExit"));
        QTest::keyClick(m_win, Qt::Key_F11);
        QVERIFY(waitUntil([&]() {
            return !m_win->property("isFullscreen").toBool()
                && m_win->visibility() == QWindow::Windowed
                && m_win->size() == preFsSize;
        }, 3000));
        QVERIFY(waitUntil([&]() { return dockedFsIcon->property("name").toString() == QStringLiteral("fullscreen"); }, 1500));

        // Verify 'F' shortcut & video double-click fullscreen toggles too
        m_win->requestActivate();
        QVERIFY(waitUntil([&]() { return m_win->isActive(); }, 1500));
        QTest::keyClick(m_win, Qt::Key_F);
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::FullScreen && m_win->geometry().contains(m_win->screen()->geometry()); }, 2500));
        QTest::keyClick(m_win, Qt::Key_F);
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::Windowed && m_win->size() == preFsSize; }, 2500));
        QQuickItem* videoMouse = findItemByName(m_win, QStringLiteral("videoMouse"));
        QVERIFY(videoMouse != nullptr);
        QTest::mouseDClick(m_win, Qt::LeftButton, Qt::NoModifier, ratioPointInWindow(videoMouse, 0.5, 0.45));
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::FullScreen && m_win->geometry().contains(m_win->screen()->geometry()); }, 2500));
        QTest::mouseDClick(m_win, Qt::LeftButton, Qt::NoModifier, ratioPointInWindow(videoMouse, 0.5, 0.45));
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::Windowed && m_win->size() == preFsSize; }, 2500));
        QTest::qWait(320);

        // 3. In-window PiP 480x270 always-on-top & exact geometry/mode restoration
        const int origW = m_win->width();
        const int origH = m_win->height();
        m_backend->setPipActive(true);
        QVERIFY(waitUntil([&]() {
            return m_backend->pipActive() && m_win->width() == 480 && m_win->height() == 270;
        }, 2500));
        QVERIFY(m_win->flags().testFlag(Qt::FramelessWindowHint));
        QVERIFY(m_win->flags().testFlag(Qt::WindowStaysOnTopHint));
        QTest::qWait(220);
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/10_pip_mode.png"));

        m_backend->setPipActive(false);
        const bool pipRestored = waitUntil([&]() {
            return !m_backend->pipActive()
                && !m_win->flags().testFlag(Qt::WindowStaysOnTopHint)
                && m_win->width() == origW
                && m_win->height() == origH;
        }, 2500);
        qInfo() << "test16 after exit PiP: pipActive=" << m_backend->pipActive()
                << "onTop=" << m_win->flags().testFlag(Qt::WindowStaysOnTopHint)
                << "size=" << m_win->size() << "orig=" << QSize(origW, origH);
        QVERIFY(pipRestored);
    }

    // Tasks 2, 3 & 5: True 50% horizontal transport centering, auto/manual right-controls collapse arrow, & borderless fullscreen top pill + toast
    void test17_transportCenteringCollapseAndBorderlessFullscreen() {
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        m_backend->setPlaylistVisible(false);
        m_backend->applyTheme(QStringLiteral("keplr-glass-dark"));
        m_win->resize(1340, 810);
        QTest::qWait(240);

        QQuickItem* dockedBar = findItemByName(m_win, QStringLiteral("dockedTransport"));
        QQuickItem* cluster = dockedBar ? findItemByName(dockedBar, QStringLiteral("transportCluster")) : nullptr;
        QQuickItem* rightDrawer = dockedBar ? findItemByName(dockedBar, QStringLiteral("rightControlsDrawer")) : nullptr;
        QQuickItem* collapseBtn = dockedBar ? findItemByName(dockedBar, QStringLiteral("rightCollapseButton")) : nullptr;
        QQuickItem* fsBtn = dockedBar ? findItemByName(dockedBar, QStringLiteral("fullscreenButton")) : nullptr;
        QVERIFY(dockedBar && cluster && rightDrawer && collapseBtn && fsBtn);

        // Verify dead-center X at wide width (within 2px of 50% bar width)
        const double wideCenterX = cluster->mapToItem(dockedBar, QPointF(cluster->width() / 2.0, 0.0)).x();
        QVERIFY2(qAbs(wideCenterX - dockedBar->width() / 2.0) <= 2.0,
                 qPrintable(QStringLiteral("Transport not centered at wide width: centerX=%1 barW=%2").arg(wideCenterX).arg(dockedBar->width())));
        QVERIFY(waitUntil([&]() { return rightDrawer->width() >= 180.0; }, 1500));

        // Narrow window so right controls come within 16px -> auto-collapse + transport remains dead-center!
        m_win->resize(760, 620);
        QVERIFY(waitUntil([&]() { return rightDrawer->width() < 2.0; }, 2200));
        const double narrowCenterX = cluster->mapToItem(dockedBar, QPointF(cluster->width() / 2.0, 0.0)).x();
        QVERIFY2(qAbs(narrowCenterX - dockedBar->width() / 2.0) <= 2.0,
                 qPrintable(QStringLiteral("Transport not centered at narrow width: centerX=%1 barW=%2").arg(narrowCenterX).arg(dockedBar->width())));
        QVERIFY(fsBtn->isVisible());
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/14_narrow_autocollapse.png"));

        // Widen back -> auto-expands smoothly
        m_win->resize(1340, 810);
        QVERIFY(waitUntil([&]() { return rightDrawer->width() >= 180.0; }, 2200));
        QTest::qWait(160);
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/15_wide_reexpanded.png"));

        // Manual click on arrow pins collapsed across resizes until clicked again
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(collapseBtn));
        QVERIFY(waitUntil([&]() { return rightDrawer->width() < 2.0; }, 2200));
        m_win->resize(1220, 810);
        QTest::qWait(220);
        QVERIFY2(rightDrawer->width() < 2.0, "Manually pinned collapsed drawer unexpectedly auto-expanded on resize!");
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(collapseBtn));
        QVERIFY(waitUntil([&]() { return rightDrawer->width() >= 180.0; }, 2200));

        // Enter real Window.FullScreen, pause to keep top pill visible, trigger toast -> zero top 1px border & zero corner radius!
        m_backend->pause();
        QMetaObject::invokeMethod(m_win, "enterFullscreen");
        QVERIFY(waitUntil([&]() {
            return m_win->property("isFullscreen").toBool()
                && m_win->visibility() == QWindow::FullScreen
                && m_win->geometry().contains(m_win->screen()->geometry());
        }, 3000));
        m_backend->showToast(QStringLiteral("Theme: Liquid Glass Dark"));
        QQuickItem* pill = findItemByName(m_win, QStringLiteral("minimalTopPill"));
        QQuickItem* toast = findItemByName(m_win, QStringLiteral("osdToastBanner"));
        QVERIFY(pill && toast);
        QVERIFY(waitUntil([&]() { return pill->isVisible() && toast->isVisible(); }, 1500));
        QTest::qWait(340);
        for (QQuickItem* host : { pill, toast }) {
            for (QObject* ch : host->findChildren<QObject*>()) {
                if (ch->property("showBorder").isValid()) {
                    QCOMPARE(ch->property("showBorder").toBool(), false);
                    QCOMPARE(ch->property("showTopHighlight").toBool(), false);
                }
            }
        }
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/16_fullscreen_borderless_top_toast.png"));

        // Right-click in fullscreen renders context menu in-scene (Popup.Item) without creating a separate HWND or dropping fullscreen HDR/DWM state
        QObject* ctxMenu = findObjectByName(m_win, QStringLiteral("contextMenu"));
        QVERIFY(ctxMenu != nullptr);
        QCOMPARE(ctxMenu->property("popupType").toInt(), 0); // QQuickPopup::Item == 0
        QTest::mouseClick(m_win, Qt::RightButton, Qt::NoModifier, QPoint(m_win->width() / 2, m_win->height() / 2));
        QVERIFY(waitUntil([&]() { return ctxMenu->property("opened").toBool(); }, 1500));
        QCOMPARE(m_win->visibility(), QWindow::FullScreen);
        QVERIFY(m_win->geometry().contains(m_win->screen()->geometry()));
        QMetaObject::invokeMethod(ctxMenu, "close");
        QVERIFY(waitUntil([&]() { return !ctxMenu->property("opened").toBool(); }, 1200));

        QMetaObject::invokeMethod(m_win, "exitFullscreen");
        QVERIFY(waitUntil([&]() { return !m_win->property("isFullscreen").toBool(); }, 3000));
        m_win->resize(1280, 780);
        QTest::qWait(320);
    }

    // Tasks 3, 4 & 5: Shady-line removal in Settings, fluid animations (210/290ms), live shortcut editing & Reset to Default
    void test18_shortcutEditingResetAndSettingsClean() {
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        if (!m_backend->playback().value(QStringLiteral("hasMedia")).toBool()) {
            m_backend->loadFile(m_video20s, QStringLiteral("ShortcutTest20s"), 0.0);
            QVERIFY(waitUntil([&]() {
                return m_backend->playback().value(QStringLiteral("hasMedia")).toBool()
                    && m_backend->playback().value(QStringLiteral("duration")).toDouble() >= 19.0;
            }, 8000));
        }

        QObject* settingsObj = findObjectByName(m_win, QStringLiteral("settingsWindow"));
        auto* settingsWin = qobject_cast<QQuickWindow*>(settingsObj);
        QVERIFY(settingsWin != nullptr);

        settingsWin->setProperty("currentTab", 4);
        QMetaObject::invokeMethod(settingsWin, "show");
        QVERIFY(waitUntil([&]() { return settingsWin->isVisible(); }, 1500));
        settingsWin->requestActivate();
        QVERIFY(waitUntil([&]() { return settingsWin->isActive(); }, 1500));
        QTest::qWait(220);

        QPointer<QQuickItem> badge = findItemByName(settingsWin, QStringLiteral("shortcutBadge_playback.playPause"));
        QPointer<QQuickItem> resetBtn = findItemByName(settingsWin, QStringLiteral("resetShortcutsButton"));
        qInfo() << "test18 lookup shortcuts=" << m_backend->shortcuts().size()
                << "badge=" << badge.data() << "resetBtn=" << resetBtn.data();
        QVERIFY(badge && resetBtn);
        settingsWin->grabWindow().save(m_shotsDir + QStringLiteral("/17_settings_shortcuts.png"));

        // Click shortcut badge -> enters recording mode -> press 'K' -> updates immediately without restart
        QTest::mouseClick(settingsWin, Qt::LeftButton, Qt::NoModifier,
                          badge->mapToScene(QPointF(badge->width() / 2.0, badge->height() / 2.0)).toPoint());
        QVERIFY(waitUntil([&]() { return badge && badge->property("recording").toBool(); }, 1200));
        QTest::keyClick(settingsWin, Qt::Key_K);
        QVERIFY(waitUntil([&]() {
            return m_backend->shortcutFor(QStringLiteral("playback.playPause")) == QStringLiteral("K");
        }, 1500));
        QTest::qWait(120);
        QPointer<QQuickItem> updatedBadge = findItemByName(settingsWin, QStringLiteral("shortcutBadge_playback.playPause"));
        QVERIFY(updatedBadge != nullptr);
        QCOMPARE(updatedBadge->property("recording").toBool(), false);

        settingsWin->close();
        QVERIFY(waitUntil([&]() { return !settingsWin->isVisible(); }, 1500));

        // Verify custom rebound shortcut "K" immediately controls playback in mainWin without restart
        m_backend->pause();
        QTest::qWait(180);
        const bool wasPlaying = m_backend->playback().value(QStringLiteral("playing")).toBool();
        m_win->requestActivate();
        QVERIFY(waitUntil([&]() { return m_win->isActive(); }, 1200));
        QTest::keyClick(m_win, Qt::Key_K);
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("playing")).toBool() != wasPlaying;
        }, 2000));

        // Reopen Settings and test "Reset to Default"
        settingsWin->setProperty("currentTab", 4);
        QMetaObject::invokeMethod(settingsWin, "show");
        QVERIFY(waitUntil([&]() { return settingsWin->isVisible(); }, 1500));
        settingsWin->requestActivate();
        QVERIFY(waitUntil([&]() { return settingsWin->isActive(); }, 1500));
        QTest::qWait(160);
        resetBtn = findItemByName(settingsWin, QStringLiteral("resetShortcutsButton"));
        QVERIFY(resetBtn != nullptr);
        QTest::mouseClick(settingsWin, Qt::LeftButton, Qt::NoModifier,
                          resetBtn->mapToScene(QPointF(resetBtn->width() / 2.0, resetBtn->height() / 2.0)).toPoint());
        QVERIFY(waitUntil([&]() {
            return m_backend->shortcutFor(QStringLiteral("playback.playPause")) == QStringLiteral("Space")
                && m_backend->shortcutFor(QStringLiteral("seek.backSmall")) == QStringLiteral("Left")
                && m_backend->shortcutFor(QStringLiteral("seek.fwdSmall")) == QStringLiteral("Right");
        }, 1500));
        QTest::qWait(120);
        QPointer<QQuickItem> resetBadge = findItemByName(settingsWin, QStringLiteral("shortcutBadge_playback.playPause"));
        QVERIFY(resetBadge != nullptr);
        QCOMPARE(resetBadge->property("recording").toBool(), false);
        settingsWin->close();
        QTest::qWait(100);
    }

    // New fixes: Dragging maximized header restores windowed, Minimal mode retains Min/Max/Close with Exit Minimal left of them,
    // editable bottom-right control ordering + pinning outside collapse arrow, and smoother 460ms collapse animation
    void test19_maximizedDragMinimalWindowBtnsAndRightToolbarOrder() {
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        m_backend->applyTheme(QStringLiteral("keplr-glass-dark"));
        m_win->resize(1280, 780);
        QTest::qWait(220);

        // 1. Maximized -> cursor drag on topBar restores Windowed
        m_win->showMaximized();
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::Maximized && m_win->width() >= 2000; }, 3000));
        QTest::qWait(180);
        m_win->requestActivate();
        QVERIFY(waitUntil([&]() { return m_win->isActive(); }, 1500));

        QQuickItem* headerDrag = findItemByName(m_win, QStringLiteral("headerDragArea"));
        QVERIFY(headerDrag != nullptr);
        const QPoint dragStart(m_win->width() / 2, 18);
        QTest::mousePress(m_win, Qt::LeftButton, Qt::NoModifier, dragStart);
        QTest::mouseMove(m_win, QPoint(dragStart.x() + 18, dragStart.y() + 28));
        QTest::mouseMove(m_win, QPoint(dragStart.x() + 36, dragStart.y() + 52));
        QTest::mouseRelease(m_win, Qt::LeftButton, Qt::NoModifier, QPoint(dragStart.x() + 36, dragStart.y() + 52));
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::Windowed && m_win->width() < 1800; }, 2500));
        QTest::qWait(160);

        // 2. Minimal mode keeps Minimize, Maximize/Restore, Close on far right, with Exit Minimal Mode to their left
        m_backend->pause();
        m_backend->setInterfaceMode(QStringLiteral("minimal"));
        QQuickItem* pill = findItemByName(m_win, QStringLiteral("minimalTopPill"));
        QVERIFY(pill && waitUntil([&]() { return pill->isVisible(); }, 2000));
        QTest::qWait(220);

        QQuickItem* exitMinBtn = findItemByName(m_win, QStringLiteral("exitMinimalModeBtn"));
        QQuickItem* minFsBtn = findItemByName(m_win, QStringLiteral("minimalFullscreenBtn"));
        QQuickItem* minMinBtn = findItemByName(m_win, QStringLiteral("minimalWinMinimizeBtn"));
        QQuickItem* minMaxBtn = findItemByName(m_win, QStringLiteral("minimalWinMaximizeBtn"));
        QQuickItem* minCloseBtn = findItemByName(m_win, QStringLiteral("minimalWinCloseBtn"));
        QVERIFY(exitMinBtn && minFsBtn && minMinBtn && minMaxBtn && minCloseBtn);
        QVERIFY(exitMinBtn->isVisible() && minFsBtn->isVisible() && minMinBtn->isVisible() && minMaxBtn->isVisible() && minCloseBtn->isVisible());
        const double xExit = exitMinBtn->mapToScene(QPointF(0, 0)).x();
        const double xFs = minFsBtn->mapToScene(QPointF(0, 0)).x();
        const double xMin = minMinBtn->mapToScene(QPointF(0, 0)).x();
        const double xMax = minMaxBtn->mapToScene(QPointF(0, 0)).x();
        const double xClose = minCloseBtn->mapToScene(QPointF(0, 0)).x();
        QVERIFY(xExit < xFs && xFs < xMin && xMin < xMax && xMax < xClose);
        QQuickItem* osdToast = findItemByName(m_win, QStringLiteral("osdToastBanner"));
        if (osdToast && osdToast->isVisible()) {
            QVERIFY(osdToast->mapToScene(QPointF(0, 0)).y() >= pill->mapToScene(QPointF(0, pill->height())).y() - 1.0);
        }
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/17_minimal_window_controls.png"));

        // Dragging maximized Minimal mode top pill also exits Maximized
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(minMaxBtn));
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::Maximized; }, 2500));
        QTest::qWait(160);
        const QPoint minDragStart(m_win->width() / 2, 32);
        QTest::mousePress(m_win, Qt::LeftButton, Qt::NoModifier, minDragStart);
        QTest::mouseMove(m_win, QPoint(minDragStart.x() + 18, minDragStart.y() + 26));
        QTest::mouseRelease(m_win, Qt::LeftButton, Qt::NoModifier, QPoint(minDragStart.x() + 18, minDragStart.y() + 26));
        QVERIFY(waitUntil([&]() { return m_win->visibility() == QWindow::Windowed && m_win->width() < 1800; }, 2500));

        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(exitMinBtn));
        QVERIFY(waitUntil([&]() { return m_backend->interfaceMode() == QStringLiteral("standard"); }, 2000));
        m_win->resize(1340, 810);
        QTest::qWait(220);

        // 3. Bottom-right controls editable order (before Fullscreen) + Collapse column checkboxes + Left/Right outside-collapse side + 780ms smooth collapse
        QQuickWindow* settingsWin = qobject_cast<QQuickWindow*>(findObjectByName(m_win, QStringLiteral("settingsWindow")));
        QVERIFY(settingsWin != nullptr);
        settingsWin->setProperty("currentTab", 3);
        QMetaObject::invokeMethod(settingsWin, "show");
        QVERIFY(waitUntil([&]() { return settingsWin->isVisible(); }, 2000));
        settingsWin->requestActivate();
        QVERIFY(waitUntil([&]() { return settingsWin->isActive(); }, 1500));
        QTest::qWait(160);

        QQuickItem* collapsePipChk = findItemByName(settingsWin, QStringLiteral("collapseCheck_pip"));
        QQuickItem* moveLeftPlBtn = findItemByName(settingsWin, QStringLiteral("moveLeftRightBtn_playlist"));
        QQuickItem* sideLeftBtn = findItemByName(settingsWin, QStringLiteral("pinnedSideLeftBtn"));
        QQuickItem* sideRightBtn = findItemByName(settingsWin, QStringLiteral("pinnedSideRightBtn"));
        QVERIFY(collapsePipChk && moveLeftPlBtn && sideLeftBtn && sideRightBtn);
        QCOMPARE(collapsePipChk->property("checked").toBool(), true);

        const QStringList beforeOrder = m_backend->layout().value(QStringLiteral("rightButtonOrder")).toStringList();
        QVERIFY(!beforeOrder.contains(QStringLiteral("fullscreen")));
        const int plBeforeIdx = beforeOrder.indexOf(QStringLiteral("playlist"));
        QVERIFY(plBeforeIdx > 0);
        QVERIFY(!m_backend->layout().value(QStringLiteral("pinnedRightButtons")).toStringList().contains(QStringLiteral("pip")));

        // Uncheck "Collapse" on PiP (keeps PiP outside collapse), move Playlist left, and choose "Left of Arrow" placement
        QTest::mouseClick(settingsWin, Qt::LeftButton, Qt::NoModifier,
                          collapsePipChk->mapToScene(QPointF(collapsePipChk->width() / 2.0, collapsePipChk->height() / 2.0)).toPoint());
        QVERIFY(waitUntil([&]() {
            return !collapsePipChk->property("checked").toBool()
                && m_backend->layout().value(QStringLiteral("pinnedRightButtons")).toStringList().contains(QStringLiteral("pip"));
        }, 1500));

        QTest::mouseClick(settingsWin, Qt::LeftButton, Qt::NoModifier,
                          moveLeftPlBtn->mapToScene(QPointF(moveLeftPlBtn->width() / 2.0, moveLeftPlBtn->height() / 2.0)).toPoint());
        QVERIFY(waitUntil([&]() {
            return m_backend->layout().value(QStringLiteral("rightButtonOrder")).toStringList().indexOf(QStringLiteral("playlist")) == plBeforeIdx - 1;
        }, 1500));

        QTest::mouseClick(settingsWin, Qt::LeftButton, Qt::NoModifier,
                          sideLeftBtn->mapToScene(QPointF(sideLeftBtn->width() / 2.0, sideLeftBtn->height() / 2.0)).toPoint());
        QVERIFY(waitUntil([&]() {
            return m_backend->layout().value(QStringLiteral("pinnedRightSide")).toString() == QStringLiteral("left");
        }, 1500));
        QTest::qWait(160);
        settingsWin->grabWindow().save(m_shotsDir + QStringLiteral("/18_settings_right_toolbar_order.png"));
        settingsWin->close();

        // Collapse drawer -> PiP sits LEFT of arrow while Fullscreen stays fixed rightmost and outside collapse!
        QQuickItem* dockedBar = findItemByName(m_win, QStringLiteral("dockedTransport"));
        QQuickItem* rightDrawer = dockedBar ? findItemByName(dockedBar, QStringLiteral("rightControlsDrawer")) : nullptr;
        QQuickItem* collapseBtn = dockedBar ? findItemByName(dockedBar, QStringLiteral("rightCollapseButton")) : nullptr;
        QQuickItem* collapseIcon = dockedBar ? findItemByName(dockedBar, QStringLiteral("rightCollapseIcon")) : nullptr;
        QQuickItem* pipBtn = dockedBar ? findItemByName(dockedBar, QStringLiteral("pipButton")) : nullptr;
        QQuickItem* fsBtn = dockedBar ? findItemByName(dockedBar, QStringLiteral("fullscreenButton")) : nullptr;
        QVERIFY(dockedBar && rightDrawer && collapseBtn && collapseIcon && pipBtn && fsBtn);
        QCOMPARE(collapseBtn->width(), fsBtn->width());
        QCOMPARE(collapseBtn->height(), fsBtn->height());
        QCOMPARE(collapseIcon->property("name").toString(), QStringLiteral("chevronLeft"));

        const double initialDrawerW = rightDrawer->width();
        QVERIFY(initialDrawerW >= 180.0);
        m_win->requestActivate();
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(collapseBtn));
        QTest::qWait(220);
        // Verify collapse width actually animates smoothly mid-transition (not 0ms snap!)
        QVERIFY2(rightDrawer->width() > 8.0 && rightDrawer->width() < initialDrawerW - 8.0,
                 qPrintable(QStringLiteral("Expected animated mid-collapse width, got %1 (from %2)").arg(rightDrawer->width()).arg(initialDrawerW)));
        QVERIFY(waitUntil([&]() { return rightDrawer->width() < 2.0; }, 2200));
        QTest::qWait(120);
        QVERIFY(pipBtn->isVisible() && pipBtn->width() > 0 && fsBtn->isVisible());
        const double xPipLeft = pipBtn->mapToScene(QPointF(0, 0)).x();
        const double xArrow = collapseBtn->mapToScene(QPointF(0, 0)).x();
        const double xFsRight = fsBtn->mapToScene(QPointF(0, 0)).x();
        QVERIFY2(xPipLeft < xArrow && xArrow < xFsRight,
                 qPrintable(QStringLiteral("Expected PiP left of arrow and Fullscreen rightmost: pip=%1 arrow=%2 fs=%3").arg(xPipLeft).arg(xArrow).arg(xFsRight)));
        m_win->grabWindow().save(m_shotsDir + QStringLiteral("/19_collapsed_with_pinned_pip.png"));

        // Switch outside-collapse placement to "Right of Arrow" -> PiP sits between arrow and Fullscreen!
        QVariantMap lNext = m_backend->layout();
        lNext.insert(QStringLiteral("pinnedRightSide"), QStringLiteral("right"));
        m_backend->updateLayout(lNext);
        QVERIFY(waitUntil([&]() {
            QQuickItem* pipRightBtn = findItemByName(dockedBar, QStringLiteral("pipButton"));
            return pipRightBtn && pipRightBtn->isVisible()
                && pipRightBtn->mapToScene(QPointF(0, 0)).x() > collapseBtn->mapToScene(QPointF(0, 0)).x()
                && pipRightBtn->mapToScene(QPointF(0, 0)).x() < fsBtn->mapToScene(QPointF(0, 0)).x();
        }, 1500));

        // Restore defaults cleanly
        m_backend->restoreDefaultLayout();
        QVERIFY(waitUntil([&]() {
            return !m_backend->layout().value(QStringLiteral("pinnedRightButtons")).toStringList().contains(QStringLiteral("pip"))
                && m_backend->layout().value(QStringLiteral("pinnedRightSide")).toString() == QStringLiteral("right");
        }, 1500));
    }

    void test20_windowsFileAssociations() {
#ifdef Q_OS_WIN
        // Verify Settings UI exposes Register File Associations & Set as Default Player buttons
        QQuickWindow* settingsWin = qobject_cast<QQuickWindow*>(findObjectByName(m_win, QStringLiteral("settingsWindow")));
        QVERIFY(settingsWin);
        settingsWin->show();
        QVERIFY(waitUntil([&]() { return settingsWin->isVisible(); }, 2000));
        QVERIFY(findItemByName(settingsWin, QStringLiteral("registerAssocBtn")) != nullptr);
        QVERIFY(findItemByName(settingsWin, QStringLiteral("setDefaultPlayerBtn")) != nullptr);
        settingsWin->close();

        const QVariantMap res = m_backend->registerFileAssociations();
        QVERIFY2(res.value(QStringLiteral("ok")).toBool(), qPrintable(res.value(QStringLiteral("error")).toString()));
        QVERIFY(res.value(QStringLiteral("count")).toInt() >= 20);
        QVERIFY(m_backend->isFileAssociationsRegistered());

        QSettings regApps(QStringLiteral("HKEY_CURRENT_USER\\Software\\RegisteredApplications"), QSettings::NativeFormat);
        QCOMPARE(regApps.value(QStringLiteral("Keplr")).toString(), QStringLiteral("Software\\Keplr\\Capabilities"));

        QSettings appCmd(QStringLiteral("HKEY_CURRENT_USER\\Software\\Classes\\Applications\\keplr.exe\\shell\\open\\command"), QSettings::NativeFormat);
        QVERIFY(appCmd.value(QStringLiteral("Default")).toString().contains(QStringLiteral("\"%1\"")));
#endif
    }

    void test21_clickTotalDurationTogglesRemainingTime() {
        m_backend->setSetting(QStringLiteral("playback.showRemainingTime"), false);
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        m_backend->setSetting(QStringLiteral("appearance.autoHideControls"), false);
        m_backend->loadFile(m_video20s, QStringLiteral("RemainingTimeTest"), 0.0);
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("playing")).toBool()
                && m_backend->playback().value(QStringLiteral("duration")).toDouble() >= 19.0;
        }, 8000));

        m_backend->pause();
        m_backend->seekAbsolute(6.0);
        QVERIFY(waitUntil([&]() { return m_backend->playback().value(QStringLiteral("position")).toDouble() >= 5.5; }, 2500));

        QQuickItem* dockedBar = findItemByName(m_win, QStringLiteral("dockedTransport"));
        QQuickItem* durBtn = dockedBar ? findItemByName(dockedBar, QStringLiteral("durationToggleButton")) : nullptr;
        QQuickItem* durLbl = dockedBar ? findItemByName(dockedBar, QStringLiteral("durationTimeLabel")) : nullptr;
        QVERIFY(dockedBar && durBtn && durLbl);
        QCOMPARE(durLbl->property("text").toString(), QStringLiteral("00:20"));

        // Click total duration -> switches to live remaining "-00:14"
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(durBtn));
        QVERIFY(waitUntil([&]() {
            return m_backend->settings().value(QStringLiteral("playback.showRemainingTime")).toBool()
                && durLbl->property("text").toString().startsWith(QStringLiteral("-"));
        }, 1500));
        const QString remAt6 = durLbl->property("text").toString();

        // Advance playback position -> remaining time counts down live!
        m_backend->seekAbsolute(12.0);
        QVERIFY(waitUntil([&]() {
            return m_backend->playback().value(QStringLiteral("position")).toDouble() >= 11.5
                && durLbl->property("text").toString() != remAt6;
        }, 2500));
        QVERIFY(durLbl->property("text").toString().startsWith(QStringLiteral("-00:0")));

        // Click again -> reverts back to total duration "00:20"
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(durBtn));
        QVERIFY(waitUntil([&]() {
            return !m_backend->settings().value(QStringLiteral("playback.showRemainingTime")).toBool()
                && durLbl->property("text").toString() == QStringLiteral("00:20");
        }, 1500));
    }

    void test22_jellyfinPluginNativePlayback() {
        // Run mock Jellyfin HTTP server on a dedicated thread (API + Intro Skipper + ThemeMedia + Video + SRT)
        class MockJellyfinThread : public QThread {
        public:
            explicit MockJellyfinThread(const QString& videoPath) : m_videoPath(videoPath) {}
            ~MockJellyfinThread() override { quit(); wait(2000); }
            std::atomic<quint16> port{0};
            std::atomic<bool> sessionStarted{false};
            std::atomic<bool> sessionStopped{false};
            std::atomic<bool> themeRequested{false};
        protected:
            void run() override {
                QTcpServer mockServer;
                if (!mockServer.listen(QHostAddress::LocalHost, 0)) return;
                port.store(mockServer.serverPort());
                QObject::connect(&mockServer, &QTcpServer::newConnection, &mockServer, [&]() {
                    while (QTcpSocket* sock = mockServer.nextPendingConnection()) {
                        QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                            const QByteArray req = sock->readAll();
                            const int sp1 = req.indexOf(' ');
                            const int sp2 = req.indexOf(' ', sp1 + 1);
                            if (sp1 <= 0 || sp2 <= sp1) return;
                            const QByteArray method = req.left(sp1);
                            const QByteArray target = req.mid(sp1 + 1, sp2 - sp1 - 1);
                            const QByteArray path = target.contains('?') ? target.left(target.indexOf('?')) : target;

                            auto sendJsonResp = [&](const QByteArray& jsonBody) {
                                QByteArray hdr = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                    + QByteArray::number(jsonBody.size()) + "\r\nConnection: close\r\n\r\n";
                                sock->write(hdr + jsonBody);
                                sock->flush();
                                sock->disconnectFromHost();
                            };

                            if (path == "/System/Info/Public") {
                                sendJsonResp(R"({"ServerName":"Keplr Mock Jellyfin","Version":"10.10.0"})");
                            } else if (path == "/QuickConnect/Enabled") {
                                sendJsonResp("true");
                            } else if (path == "/Users/AuthenticateByName" && method == "POST") {
                                const int hdrEnd = req.indexOf("\r\n\r\n");
                                const QByteArray bodyBytes = hdrEnd >= 0 ? req.mid(hdrEnd + 4) : QByteArray();
                                const QJsonObject obj = QJsonDocument::fromJson(bodyBytes).object();
                                if (!req.toLower().contains("content-type: application/json")
                                    || obj.value(QStringLiteral("Username")).toString() != QStringLiteral("alice")) {
                                    sock->write("HTTP/1.1 415 Unsupported Media Type\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                                    sock->flush();
                                    sock->disconnectFromHost();
                                } else {
                                    sendJsonResp(R"({"AccessToken":"jf-mock-tok","User":{"Id":"user-1","Name":"alice"}})");
                                }
                            } else if (path == "/Users/user-1/Views") {
                                sendJsonResp(R"({"Items":[{"Id":"lib-1","Name":"Movies","Type":"CollectionFolder","CollectionType":"movies"},{"Id":"lib-tv","Name":"Shows","Type":"CollectionFolder","CollectionType":"tvshows"}]})");
                            } else if (path == "/Users/user-1/Items") {
                                if (target.contains("ParentId=lib-tv") && target.contains("IncludeItemTypes=Series")) {
                                    sendJsonResp(R"({"Items":[{"Id":"ser-1","Name":"Starlight","Type":"Series","ProductionYear":2024}],"TotalRecordCount":1})");
                                } else {
                                    sendJsonResp(R"({"Items":[],"TotalRecordCount":0})");
                                }
                            } else if (path == "/Shows/ser-1/Seasons") {
                                sendJsonResp(R"({"Items":[{"Id":"sea-1","Name":"Season 1","Type":"Season"}]})");
                            } else if (path == "/Shows/ser-1/Episodes") {
                                sendJsonResp(R"({"Items":[{"Id":"ep-1","Name":"Pilot","Type":"Episode","SeriesName":"Starlight","SeriesId":"ser-1","SeasonId":"sea-1","ParentIndexNumber":1,"IndexNumber":1,"RunTimeTicks":200000000,"MediaSources":[{"Id":"ep1-ms","Container":"mp4"}]},{"Id":"ep-2","Name":"Orbit","Type":"Episode","SeriesName":"Starlight","SeriesId":"ser-1","SeasonId":"sea-1","ParentIndexNumber":1,"IndexNumber":2,"RunTimeTicks":200000000,"MediaSources":[{"Id":"ep2-ms","Container":"mp4"}]}]})");
                            } else if (path == "/Users/user-1/Items/ep-1" || path == "/Items/ep-1/PlaybackInfo") {
                                sendJsonResp(R"({"Id":"ep-1","Name":"Pilot","Type":"Episode","SeriesName":"Starlight","SeriesId":"ser-1","SeasonId":"sea-1","ParentIndexNumber":1,"IndexNumber":1,"RunTimeTicks":200000000,"MediaSources":[{"Id":"ep1-ms","Container":"mp4"}]})");
                            } else if (path == "/Users/user-1/Items/ep-2" || path == "/Items/ep-2/PlaybackInfo") {
                                sendJsonResp(R"({"Id":"ep-2","Name":"Orbit","Type":"Episode","SeriesName":"Starlight","SeriesId":"ser-1","SeasonId":"sea-1","ParentIndexNumber":1,"IndexNumber":2,"RunTimeTicks":200000000,"MediaSources":[{"Id":"ep2-ms","Container":"mp4"}]})");
                            } else if (path == "/Items/ser-1/ThemeMedia" || path == "/Items/ep-1/ThemeMedia" || path == "/Items/ep-2/ThemeMedia") {
                                sendJsonResp(R"({"ThemeSongsResult":{"Items":[]},"ThemeVideosResult":{"Items":[]}})");
                            } else if (path == "/MediaSegments/ep-1" || path == "/MediaSegments/ep-2"
                                    || path == "/Episode/ep-1/IntroSkipperSegments" || path == "/Episode/ep-1/IntroTimestamps"
                                    || path == "/Episode/ep-2/IntroSkipperSegments" || path == "/Episode/ep-2/IntroTimestamps") {
                                sendJsonResp("{}");
                            } else if (path == "/Users/user-1/Items/Resume" || path == "/Shows/NextUp") {
                                sendJsonResp(R"({"Items":[]})");
                            } else if (path == "/Users/user-1/Items/Latest") {
                                sendJsonResp(R"([{"Id":"mov-1","Name":"Cosmic Horizon","Type":"Movie","ProductionYear":2025,"RunTimeTicks":200000000}])");
                            } else if (path == "/Users/user-1/Items/mov-1" || path == "/Items/mov-1/PlaybackInfo") {
                                sendJsonResp(R"({"Id":"mov-1","Name":"Cosmic Horizon","Type":"Movie","ProductionYear":2025,"RunTimeTicks":200000000,"MediaSources":[{"Id":"ms-1","Container":"mp4","MediaStreams":[{"Index":0,"Type":"Video","Codec":"h264","Width":1280,"Height":720},{"Index":1,"Type":"Audio","Codec":"aac","Language":"eng","IsDefault":true},{"Index":2,"Type":"Subtitle","Codec":"srt","Language":"eng","DisplayTitle":"English SRT","IsExternal":true}]}]})");
                            } else if (path == "/Items/mov-1/ThemeMedia") {
                                themeRequested.store(true);
                                sendJsonResp(R"({"ThemeSongsResult":{"Items":[{"Id":"theme-1","Name":"Main Theme"}]},"ThemeVideosResult":{"Items":[]}})");
                            } else if (path == "/MediaSegments/mov-1") {
                                sendJsonResp(R"({"Items":[{"Type":"Intro","StartTicks":0,"EndTicks":140000000}]})");
                            } else if (path == "/Episode/mov-1/IntroSkipperSegments" || path == "/Episode/mov-1/IntroTimestamps") {
                                sendJsonResp("{}");
                            } else if (path == "/Sessions/Playing") {
                                sessionStarted.store(true);
                                sendJsonResp("{}");
                            } else if (path == "/Sessions/Playing/Progress") {
                                sendJsonResp("{}");
                            } else if (path == "/Sessions/Playing/Stopped") {
                                sessionStopped.store(true);
                                sendJsonResp("{}");
                            } else if (path == "/Videos/mov-1/ms-1/Subtitles/2/0/Stream.srt") {
                                const QByteArray srt = "1\r\n00:00:00,000 --> 00:00:10,000\r\nJellyfin External Subtitle Active\r\n";
                                sock->write("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: "
                                    + QByteArray::number(srt.size()) + "\r\nConnection: close\r\n\r\n" + srt);
                                sock->flush();
                                sock->disconnectFromHost();
                            } else if (path == "/Videos/mov-1/stream" || path == "/Videos/ep-1/stream" || path == "/Videos/ep-2/stream" || path == "/Audio/theme-1/stream") {
                                QFile f(m_videoPath);
                                if (f.open(QIODevice::ReadOnly)) {
                                    const qint64 total = f.size();
                                    const QByteArray mime = path.startsWith("/Audio/") ? QByteArray("audio/mp4") : QByteArray("video/mp4");
                                    qint64 rangeStart = 0;
                                    qint64 rangeEnd = total - 1;
                                    bool isRange = false;
                                    const int rIdx = req.toLower().indexOf("\r\nrange: bytes=");
                                    if (rIdx >= 0 && total > 0) {
                                        const int valStart = rIdx + 15;
                                        const int lineEnd = req.indexOf("\r\n", valStart);
                                        const QByteArray spec = (lineEnd > valStart ? req.mid(valStart, lineEnd - valStart) : req.mid(valStart)).trimmed();
                                        const QList<QByteArray> bounds = spec.split('-');
                                        if (bounds.size() == 2) {
                                            bool okS = false;
                                            const qint64 s = bounds[0].trimmed().toLongLong(&okS);
                                            if (okS && s >= 0 && s < total) {
                                                rangeStart = s;
                                                bool okE = false;
                                                const qint64 e = bounds[1].trimmed().toLongLong(&okE);
                                                if (okE && e >= rangeStart && e < total) rangeEnd = e;
                                                isRange = true;
                                            }
                                        }
                                    }
                                    const qint64 len = (total > 0) ? (rangeEnd - rangeStart + 1) : 0;
                                    QByteArray hdr;
                                    if (isRange) {
                                        hdr = "HTTP/1.1 206 Partial Content\r\nContent-Type: " + mime
                                            + "\r\nAccept-Ranges: bytes\r\nContent-Range: bytes "
                                            + QByteArray::number(rangeStart) + "-" + QByteArray::number(rangeEnd) + "/" + QByteArray::number(total)
                                            + "\r\nContent-Length: " + QByteArray::number(len) + "\r\nConnection: close\r\n\r\n";
                                    } else {
                                        hdr = "HTTP/1.1 200 OK\r\nContent-Type: " + mime
                                            + "\r\nAccept-Ranges: bytes\r\nContent-Length: " + QByteArray::number(total)
                                            + "\r\nConnection: close\r\n\r\n";
                                    }
                                    sock->write(hdr);
                                    if (method != "HEAD" && len > 0) {
                                        f.seek(rangeStart);
                                        sock->write(f.read(len));
                                    }
                                } else {
                                    sock->write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                                }
                                sock->flush();
                                sock->disconnectFromHost();
                            } else {
                                sock->write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                                sock->flush();
                                sock->disconnectFromHost();
                            }
                        });
                    }
                });
                exec();
            }
            QString m_videoPath;
        };

        MockJellyfinThread mockThread(m_video20s);
        mockThread.start();
        QVERIFY(waitUntil([&]() { return mockThread.port.load() != 0; }, 2000));
        const quint16 port = mockThread.port.load();

        // Confirm Keplr starts clean with zero preinstalled plugins, then install standalone Jellyfin .keplr-plugin archive!
        QVERIFY(m_backend->plugins().isEmpty());
        const QString srcPluginDir = QStringLiteral(QT_TESTCASE_SOURCEDIR "/plugins/keplr.streaming.jellyfin");
        QVERIFY(QFile::exists(srcPluginDir + QStringLiteral("/manifest.json")));
        const QString archivePath = m_tempDataDir.path() + QStringLiteral("/keplr-jellyfin.keplr-plugin");
        QVERIFY(QProcess::execute(QStringLiteral("tar"), { QStringLiteral("-a"), QStringLiteral("-c"), QStringLiteral("-f"), archivePath, QStringLiteral("-C"), srcPluginDir, QStringLiteral(".") }) == 0);
        const QVariantMap instRes = m_backend->installPluginArchive(archivePath);
        QVERIFY2(instRes.value(QStringLiteral("ok")).toBool(), qPrintable(instRes.value(QStringLiteral("error")).toString()));

        // Reset to stopped empty state and open dynamic Jellyfin plugin from empty-state hero button
        m_backend->stop();
        m_backend->setInterfaceMode(QStringLiteral("standard"));
        QTest::qWait(200);

        QQuickItem* emptyJfBtn = findItemByName(m_win, QStringLiteral("emptyPluginBtn_keplr.streaming.jellyfin"));
        QQuickItem* host = findItemByName(m_win, QStringLiteral("pluginWorkspaceHost"));
        QVERIFY(emptyJfBtn && host);
        QVERIFY(waitUntil([&]() { return emptyJfBtn->isVisible(); }, 1500));
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(emptyJfBtn));

        QQuickItem* grantBtn = nullptr;
        QVERIFY(waitUntil([&]() {
            grantBtn = findItemByName(host, QStringLiteral("pluginEnableGrantBtn"));
            return host->property("workspaceOpen").toBool() && host->isVisible() && grantBtn && grantBtn->isVisible();
        }, 2000));
        QTest::qWait(80);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(grantBtn));

        QQuickItem* srvField = nullptr;
        QQuickItem* usrField = nullptr;
        QQuickItem* signInBtn = nullptr;
        QVERIFY(waitUntil([&]() {
            srvField = findItemByName(host, QStringLiteral("jellyfinServerField"));
            usrField = findItemByName(host, QStringLiteral("jellyfinUserField"));
            signInBtn = findItemByName(host, QStringLiteral("jellyfinSignInBtn"));
            return srvField && srvField->isVisible() && usrField && signInBtn;
        }, 2500));
        srvField->setProperty("text", QStringLiteral("http://127.0.0.1:%1").arg(port));
        usrField->setProperty("text", QStringLiteral("alice"));
        QTest::qWait(80);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(signInBtn));

        // Open item details -> verifies Theme Player /ThemeMedia starts -> select SRT -> click Play in Keplr
        QQuickItem* jfRootDiag = findItemByName(host, QStringLiteral("jellyfinPluginRoot"));
        QQuickItem* latestCard = nullptr;
        QVERIFY2(waitUntil([&]() {
            latestCard = findItemByName(host, QStringLiteral("jellyfinLatestCard_0"));
            return latestCard && latestCard->isVisible();
        }, 4000), qPrintable(QStringLiteral("connected=%1 mode=%2 err=%3 latestLen=%4")
            .arg(jfRootDiag ? jfRootDiag->property("connected").toBool() : false)
            .arg(jfRootDiag ? jfRootDiag->property("viewMode").toString() : QString())
            .arg(jfRootDiag ? jfRootDiag->property("errorMsg").toString() : QString())
            .arg(jfRootDiag ? jfRootDiag->property("latestItems").toList().size() : -1)));
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(latestCard));

        QQuickItem* playBtn = nullptr;
        QVERIFY(waitUntil([&]() {
            playBtn = findItemByName(host, QStringLiteral("jellyfinPlayBtn"));
            return playBtn && playBtn->isVisible() && mockThread.themeRequested.load();
        }, 3500));
        QQuickItem* jfRoot = findItemByName(host, QStringLiteral("jellyfinPluginRoot"));
        QVERIFY(jfRoot);
        jfRoot->setProperty("selectedSubIdx", 2);
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(playBtn));

        // Confirm native libmpv plays stream, external SRT attaches, /Sessions/Playing fires, and Skip Intro overlay appears!
        QQuickItem* skipBtn = nullptr;
        QQuickItem* backBtn = nullptr;
        QVERIFY2(waitUntil([&]() {
            const auto pb = m_backend->playback();
            skipBtn = findItemByName(m_win, QStringLiteral("jfSkipSegmentBtn"));
            backBtn = findItemByName(m_win, QStringLiteral("backToPluginHeaderBtn"));
            return !host->property("workspaceOpen").toBool()
                && pb.value(QStringLiteral("hasMedia")).toBool()
                && pb.value(QStringLiteral("playing")).toBool()
                && pb.value(QStringLiteral("mediaTitle")).toString() == QStringLiteral("Cosmic Horizon (2025)")
                && mockThread.sessionStarted.load()
                && pb.value(QStringLiteral("subtitleTracks")).toList().size() >= 1
                && skipBtn && skipBtn->isVisible()
                && backBtn && backBtn->isVisible();
        }, 8000), qPrintable(QStringLiteral("ws=%1 has=%2 play=%3 paused=%4 eof=%5 pos=%6 dur=%7 err=%8 title=%9 sess=%10 subs=%11 skip=%12 back=%13 pluginId=%14")
            .arg(host->property("workspaceOpen").toBool())
            .arg(m_backend->playback().value(QStringLiteral("hasMedia")).toBool())
            .arg(m_backend->playback().value(QStringLiteral("playing")).toBool())
            .arg(m_backend->playback().value(QStringLiteral("paused")).toBool())
            .arg(m_backend->playback().value(QStringLiteral("eofReached")).toBool())
            .arg(m_backend->playback().value(QStringLiteral("position")).toDouble())
            .arg(m_backend->playback().value(QStringLiteral("duration")).toDouble())
            .arg(m_backend->playback().value(QStringLiteral("lastError")).toString())
            .arg(m_backend->playback().value(QStringLiteral("mediaTitle")).toString())
            .arg(mockThread.sessionStarted.load())
            .arg(m_backend->playback().value(QStringLiteral("subtitleTracks")).toList().size())
            .arg(skipBtn && skipBtn->isVisible())
            .arg(backBtn && backBtn->isVisible())
            .arg(m_backend->activeMediaPluginId())));

        // Click "Skip Intro ->" -> position jumps past 14.0s!
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(skipBtn));
        QVERIFY(waitUntil([&]() { return m_backend->playback().value(QStringLiteral("position")).toDouble() >= 13.5; }, 3000));

        // Click "<- Back to Jellyfin" -> stops playback, reports /Sessions/Playing/Stopped, and re-opens Jellyfin!
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(backBtn));
        QVERIFY(waitUntil([&]() {
            return !m_backend->playback().value(QStringLiteral("hasMedia")).toBool()
                && host->property("workspaceOpen").toBool()
                && mockThread.sessionStopped.load();
        }, 4000));

        // Verify Shows library loads Series-wise (IncludeItemTypes=Series) and Episode Next/Previous switches episodes cleanly
        jfRoot = nullptr;
        QVERIFY(waitUntil([&]() {
            jfRoot = findItemByName(host, QStringLiteral("jellyfinPluginRoot"));
            return jfRoot != nullptr;
        }, 2500));
        QQuickItem* showsLibCard = nullptr;
        QMetaObject::invokeMethod(jfRoot, "loadHome");
        QVERIFY(waitUntil([&]() {
            showsLibCard = findItemByName(host, QStringLiteral("jellyfinLibCard_1"));
            return showsLibCard && showsLibCard->isVisible();
        }, 3000));
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(showsLibCard));
        QQuickItem* seriesCard = nullptr;
        QVERIFY(waitUntil([&]() {
            seriesCard = findItemByName(host, QStringLiteral("jellyfinGridCard_0"));
            return jfRoot->property("libraryItems").toList().size() == 1
                && seriesCard && seriesCard->isVisible();
        }, 3000));
        QCOMPARE(jfRoot->property("libraryItems").toList().first().toMap().value(QStringLiteral("itemType")).toString(), QStringLiteral("Series"));

        // Open Series -> click Episode 1 details (which clears & reloads episodes) -> Play -> verify Next & Previous work!
        QMetaObject::invokeMethod(jfRoot, "openItemDetails", Q_ARG(QVariant, QVariant::fromValue(QVariantMap{
            {QStringLiteral("id"), QStringLiteral("ep-1")},
            {QStringLiteral("name"), QStringLiteral("Pilot")},
            {QStringLiteral("itemType"), QStringLiteral("Episode")},
            {QStringLiteral("seriesId"), QStringLiteral("ser-1")},
            {QStringLiteral("seriesName"), QStringLiteral("Starlight")},
            {QStringLiteral("seasonId"), QStringLiteral("sea-1")}
        })));
        QQuickItem* epPlayBtn = nullptr;
        QVERIFY(waitUntil([&]() {
            epPlayBtn = findItemByName(host, QStringLiteral("jellyfinPlayBtn"));
            return jfRoot->property("detailItem").toMap().value(QStringLiteral("id")).toString() == QStringLiteral("ep-1")
                && epPlayBtn && epPlayBtn->isVisible();
        }, 3000));
        QTest::mouseClick(m_win, Qt::LeftButton, Qt::NoModifier, centerInWindow(epPlayBtn));
        QVERIFY2(waitUntil([&]() {
            const auto pb = m_backend->playback();
            return !host->property("workspaceOpen").toBool()
                && pb.value(QStringLiteral("playing")).toBool()
                && pb.value(QStringLiteral("mediaTitle")).toString() == QStringLiteral("Starlight — S01E01 · Pilot")
                && m_backend->activeQueueIndex() == 0;
        }, 6000), qPrintable(QStringLiteral("ws=%1 play=%2 title=%3 qIdx=%4")
            .arg(host->property("workspaceOpen").toBool())
            .arg(m_backend->playback().value(QStringLiteral("playing")).toBool())
            .arg(m_backend->playback().value(QStringLiteral("mediaTitle")).toString())
            .arg(m_backend->activeQueueIndex())));

        // Next -> switches to S01E02 · Orbit; Previous -> switches back to S01E01 · Pilot
        m_backend->playNext();
        QVERIFY(waitUntil([&]() {
            return m_backend->activeQueueIndex() == 1
                && m_backend->playback().value(QStringLiteral("mediaTitle")).toString() == QStringLiteral("Starlight — S01E02 · Orbit");
        }, 6000));
        m_backend->playPrevious();
        QVERIFY(waitUntil([&]() {
            return m_backend->activeQueueIndex() == 0
                && m_backend->playback().value(QStringLiteral("mediaTitle")).toString() == QStringLiteral("Starlight — S01E01 · Pilot");
        }, 6000));

        host->setProperty("workspaceOpen", false);
        mockThread.quit();
        mockThread.wait(2000);
    }
};

int main(int argc, char* argv[]) {
    QCoreApplication::setAttribute(Qt::AA_ShareOpenGLContexts);
    QQuickWindow::setGraphicsApi(QSGRendererInterface::OpenGL);
    QQuickWindow::setDefaultAlphaBuffer(true);

    QSurfaceFormat fmt;
    fmt.setRenderableType(QSurfaceFormat::OpenGL);
    fmt.setSwapBehavior(QSurfaceFormat::DoubleBuffer);
    fmt.setAlphaBufferSize(8);
    fmt.setSwapInterval(1);
    QSurfaceFormat::setDefaultFormat(fmt);

    QApplication app(argc, argv);
    KeplrGuiTest tc;
    return QTest::qExec(&tc, argc, argv);
}

#include "tst_keplr_gui.moc"
