cmake_minimum_required(VERSION 3.24)
project(Keplr VERSION 1.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

list(APPEND CMAKE_MODULE_PATH "${CMAKE_SOURCE_DIR}/cmake")

find_package(Qt6 REQUIRED COMPONENTS
    Core
    Gui
    Widgets
    Qml
    Quick
    QuickControls2
    OpenGL
    Svg
    Test
)
find_package(LibMpv REQUIRED)

qt_standard_project_setup(REQUIRES 6.5)

# Build Rust keplr_core static library via Cargo
set(RUST_CORE_DIR "${CMAKE_SOURCE_DIR}/rust_core")
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    set(RUST_PROFILE "debug")
    set(RUST_CARGO_FLAGS "")
else()
    set(RUST_PROFILE "release")
    set(RUST_CARGO_FLAGS "--release")
endif()

if(WIN32)
    set(KEPLR_CORE_LIB "${RUST_CORE_DIR}/target/${RUST_PROFILE}/keplr_core.lib")
else()
    set(KEPLR_CORE_LIB "${RUST_CORE_DIR}/target/${RUST_PROFILE}/libkeplr_core.a")
endif()

add_custom_target(keplr_core_rust
    COMMAND cargo build ${RUST_CARGO_FLAGS}
    BYPRODUCTS "${KEPLR_CORE_LIB}"
    WORKING_DIRECTORY "${RUST_CORE_DIR}"
    COMMENT "Building Rust keplr_core static library (${RUST_PROFILE})"
    USES_TERMINAL
)

set(KEPLR_BRIDGE_SOURCES
    qt_ui/bridge/KeplrBackend.h
    qt_ui/bridge/KeplrBackend.cpp
    qt_ui/bridge/MpvVideoItem.h
    qt_ui/bridge/MpvVideoItem.cpp
    qt_ui/bridge/VirtualPlaylistModel.h
    qt_ui/bridge/VirtualPlaylistModel.cpp
    qt_ui/bridge/ThumbnailProvider.h
    qt_ui/bridge/ThumbnailProvider.cpp
    qt_ui/bridge/NativeWindowFx.h
    qt_ui/bridge/NativeWindowFx.cpp
    qt_ui/bridge/WindowsAssoc.h
    qt_ui/bridge/WindowsAssoc.cpp
)

set_source_files_properties(
    qt_ui/qml/components/KeplrTheme.qml
    PROPERTIES QT_QML_SINGLETON_TYPE TRUE
)

set(QML_FILES
    qt_ui/qml/Main.qml
    qt_ui/qml/PipWindow.qml
    qt_ui/qml/components/KeplrTheme.qml
    qt_ui/qml/components/KeplrIcon.qml
    qt_ui/qml/components/KeplrButton.qml
    qt_ui/qml/components/KeplrCheckBox.qml
    qt_ui/qml/components/KeplrComboBox.qml
    qt_ui/qml/components/KeplrSlider.qml
    qt_ui/qml/components/KeplrTextField.qml
    qt_ui/qml/components/KeplrMenu.qml
    qt_ui/qml/components/KeplrMenuItem.qml
    qt_ui/qml/components/KeplrMenuSeparator.qml
    qt_ui/qml/components/KeplrGlassPanel.qml
    qt_ui/qml/components/TimelineBar.qml
    qt_ui/qml/components/TransportControls.qml
    qt_ui/qml/components/MainAppMenu.qml
    qt_ui/qml/components/VideoContextMenu.qml
    qt_ui/qml/components/StatsOverlay.qml
    qt_ui/qml/components/PlaylistDrawer.qml
    qt_ui/qml/components/PluginWorkspaceHost.qml
    qt_ui/qml/components/PluginOverlayHost.qml
    qt_ui/qml/dialogs/AboutDialog.qml
    qt_ui/qml/dialogs/MediaInfoDialog.qml
    qt_ui/qml/dialogs/OpenUrlDialog.qml
    qt_ui/qml/dialogs/ClipStudioWindow.qml
    qt_ui/qml/dialogs/AudioEqWindow.qml
    qt_ui/qml/dialogs/IptvEpgWindow.qml
    qt_ui/qml/dialogs/LibraryWindow.qml
    qt_ui/qml/dialogs/PluginsWindow.qml
    qt_ui/qml/dialogs/SettingsWindow.qml
)

qt_add_library(keplr_ui STATIC ${KEPLR_BRIDGE_SOURCES})
add_dependencies(keplr_ui keplr_core_rust)

qt_add_qml_module(keplr_ui
    URI KeplrUI
    VERSION 1.0
    QML_FILES ${QML_FILES}
    RESOURCES
        assets/icons/icon.png
)

target_include_directories(keplr_ui PUBLIC
    "${CMAKE_SOURCE_DIR}/qt_ui"
    "${CMAKE_SOURCE_DIR}/rust_core/include"
    "${LIBMPV_INCLUDE_DIR}"
)

target_link_libraries(keplr_ui PUBLIC
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::OpenGL
    Qt6::Svg
    LibMpv::LibMpv
    "${KEPLR_CORE_LIB}"
)

if(WIN32)
    target_link_libraries(keplr_ui PUBLIC
        ws2_32 userenv bcrypt ntdll crypt32 secur32 advapi32
        ole32 shell32 iphlpapi ncrypt propsys runtimeobject
        dwmapi user32 opengl32
    )
endif()

set(APP_ENTRY_SOURCES qt_ui/main.cpp)
if(WIN32)
    list(APPEND APP_ENTRY_SOURCES assets/icons/keplr.rc assets/icons/keplr.manifest)
endif()

qt_add_executable(keplr
    WIN32
    ${APP_ENTRY_SOURCES}
)

target_link_libraries(keplr PRIVATE
    keplr_ui
    keplr_uiplugin
)

if(WIN32)
    if(LIBMPV_RUNTIME_DLL)
        add_custom_command(TARGET keplr POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                "${LIBMPV_RUNTIME_DLL}"
                "$<TARGET_FILE_DIR:keplr>/libmpv-2.dll"
            COMMENT "Copying libmpv-2.dll next to keplr.exe"
        )
    endif()

    find_program(WINDEPLOYQT_EXE windeployqt HINTS "${Qt6_DIR}/../../../bin")
    if(WINDEPLOYQT_EXE)
        add_custom_command(TARGET keplr POST_BUILD
            COMMAND "${WINDEPLOYQT_EXE}" --qmldir "${CMAKE_SOURCE_DIR}/qt_ui/qml" --no-translations "$<TARGET_FILE:keplr>"
            COMMENT "Deploying Qt 6 runtime DLLs & QML modules"
        )
    endif()
endif()

option(KEPLR_BUILD_GUI_TESTS "Build Qt Test GUI & libmpv integration test suite" ON)
if(KEPLR_BUILD_GUI_TESTS)
    enable_testing()
    qt_add_executable(keplr_gui_tests
        qt_ui/tests/tst_keplr_gui.cpp
    )
    target_link_libraries(keplr_gui_tests PRIVATE
        keplr_ui
        keplr_uiplugin
        Qt6::Test
    )
    add_test(NAME keplr_gui_tests COMMAND keplr_gui_tests)
endif()
