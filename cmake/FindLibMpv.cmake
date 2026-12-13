find_path(LIBMPV_INCLUDE_DIR
    NAMES mpv/client.h
    HINTS "${CMAKE_SOURCE_DIR}/third_party/libmpv/include"
)

find_library(LIBMPV_LIBRARY
    NAMES libmpv mpv
    HINTS "${CMAKE_SOURCE_DIR}/third_party/libmpv"
)

if(WIN32)
    find_file(LIBMPV_RUNTIME_DLL
        NAMES libmpv-2.dll mpv-2.dll
        HINTS "${CMAKE_SOURCE_DIR}/third_party/libmpv"
    )
endif()

include(FindPackageHandleStandardArgs)
find_package_handle_standard_args(LibMpv REQUIRED_VARS LIBMPV_INCLUDE_DIR LIBMPV_LIBRARY)

if(LibMpv_FOUND AND NOT TARGET LibMpv::LibMpv)
    add_library(LibMpv::LibMpv UNKNOWN IMPORTED)
    set_target_properties(LibMpv::LibMpv PROPERTIES
        IMPORTED_LOCATION "${LIBMPV_LIBRARY}"
        INTERFACE_INCLUDE_DIRECTORIES "${LIBMPV_INCLUDE_DIR}"
    )
endif()
