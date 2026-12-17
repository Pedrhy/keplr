#include "bridge/MpvVideoItem.h"
#include "bridge/NativeWindowFx.h"
#include "bridge/KeplrBackend.h"
#include "bridge/ThumbnailProvider.h"
#include "bridge/VirtualPlaylistModel.h"

#include <QApplication>
#include <QFile>
#include <QIcon>
#include <QMutex>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlExtensionPlugin>
#include <QQuickStyle>

Q_IMPORT_QML_PLUGIN(KeplrUIPlugin)
#include <QQuickWindow>
#include <QSurfaceFormat>
#include <QTextStream>
#include <QTimer>

namespace {
QMutex g_logMutex;
QString g_logFilePath;

void keplrMessageHandler(QtMsgType type, const QMessageLogContext&, const QString& msg) {
    if (g_logFilePath.isEmpty()) return;
    QMutexLocker lock(&g_logMutex);
    QFile f(g_logFilePath);
    if (f.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text)) {
        const char* tag = "INFO";
        if (type == QtWarningMsg) tag = "WARN";
        else if (type == QtCriticalMsg) tag = "CRIT";
        else if (type == QtFatalMsg) tag = "FATAL";
        else if (type == QtDebugMsg) tag = "DBG";
        QTextStream ts(&f);
        ts << "[" << tag << "] " << msg << "\n";
    }
}
} // namespace

int main(int argc, char* argv[]) {
    g_logFilePath = qEnvironmentVariable("KEPLR_LOG_FILE");
    if (!g_logFilePath.isEmpty()) {
        QFile::remove(g_logFilePath);
        qInstallMessageHandler(keplrMessageHandler);
    }
    qInfo() << "Starting Keplr";
    // Share OpenGL contexts across MainWindow & PiP Window and use OpenGL RHI for libmpv render API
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
    app.setApplicationName(QStringLiteral("Keplr"));
    app.setOrganizationName(QStringLiteral("Keplr"));
    app.setApplicationVersion(QStringLiteral("1.0.2"));
    app.setWindowIcon(QIcon(QStringLiteral(":/qt/qml/KeplrUI/assets/icons/icon.png")));

    QQuickStyle::setStyle(QStringLiteral("Basic"));

    keplr::KeplrBackend backend;
    if (!backend.initialize()) {
        qCritical() << "keplr::KeplrBackend::initialize() failed";
        return 1;
    }
    qInfo() << "KeplrBackend initialized";

    keplr::NativeWindowFx windowFx;

    qmlRegisterUncreatableType<keplr::KeplrBackend>("Keplr", 1, 0, "KeplrBackend", QStringLiteral("Singleton"));
    qmlRegisterUncreatableType<keplr::NativeWindowFx>("Keplr", 1, 0, "NativeWindowFx", QStringLiteral("Singleton"));
    qmlRegisterType<keplr::MpvVideoItem>("Keplr", 1, 0, "MpvVideoItem");
    qmlRegisterType<keplr::VirtualPlaylistModel>("Keplr", 1, 0, "VirtualPlaylistModel");

    QQmlApplicationEngine engine;
    QObject::connect(&engine, &QQmlApplicationEngine::warnings, [](const QList<QQmlError>& errs) {
        for (const auto& e : errs) {
            qCritical() << "QML:" << e.toString();
        }
    });
    engine.addImageProvider(QStringLiteral("thumbnails"), new keplr::ThumbnailProvider(backend.coreHandle()));
    engine.rootContext()->setContextProperty(QStringLiteral("keplr"), &backend);
    engine.rootContext()->setContextProperty(QStringLiteral("windowFx"), &windowFx);

    QObject::connect(&app, &QCoreApplication::aboutToQuit, &backend, &keplr::KeplrBackend::shutdown);

    engine.loadFromModule("KeplrUI", "Main");
    if (engine.rootObjects().isEmpty()) {
        qCritical() << "engine.loadFromModule(KeplrUI, Main) produced 0 root objects";
        return 1;
    }
    qInfo() << "Main.qml loaded cleanly";

    // Load media file if launched with a file path argument
    const QStringList args = app.arguments();
    for (int i = 1; i < args.size(); ++i) {
        if (!args[i].startsWith(QStringLiteral("--"))) {
            const QString fileArg = args[i];
            QTimer::singleShot(80, &backend, [&backend, fileArg]() {
                backend.loadFile(fileArg);
            });
            break;
        }
    }

    return app.exec();
}
