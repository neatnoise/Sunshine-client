include_guard(GLOBAL)

include(ExternalProject)

# libplacebo requires meson and ninja to build.
find_program(MESON_EXECUTABLE meson)
find_program(NINJA_EXECUTABLE ninja)

if(NOT MESON_EXECUTABLE OR NOT NINJA_EXECUTABLE)
    message(STATUS "libplacebo: meson or ninja not found, placebo presenter disabled")
    set(SUNSHINE_PLACEBO_AVAILABLE FALSE CACHE BOOL "libplacebo is available" FORCE)
    return()
endif()

CPMGetPackage(libplacebo)
set(PLACEBO_SOURCE_DIR "${libplacebo_SOURCE_DIR}")
set(PLACEBO_BUILD_ROOT "${CMAKE_BINARY_DIR}/third-party/libplacebo/${LIBPLACEBO_VERSION}")
set(PLACEBO_BUILD_DIR "${PLACEBO_BUILD_ROOT}/build")
set(PLACEBO_INSTALL_DIR "${PLACEBO_BUILD_ROOT}/install")

set(SUNSHINE_PLACEBO_EXTERNAL_TARGET placebo_external_host)

file(MAKE_DIRECTORY "${PLACEBO_INSTALL_DIR}/include")
file(MAKE_DIRECTORY "${PLACEBO_INSTALL_DIR}/lib")

if(NOT EXISTS "${PLACEBO_SOURCE_DIR}/meson.build")
    message(FATAL_ERROR "libplacebo meson.build not found in ${PLACEBO_SOURCE_DIR}")
endif()

# Base meson options (all platforms)
set(PLACEBO_MESON_OPTIONS
    -Ddemos=false
    -Dtests=false
    -Dbench=false
    -Dfuzz=false
    -Dshaderc=disabled
    -Dlcms=disabled
    -Dlibdovi=disabled
    -Dxxhash=disabled
    -Dunwind=disabled
    --default-library=static
    --buildtype=release
    "--prefix=${PLACEBO_INSTALL_DIR}"
)

# Check for glslang (required for SPIR-V compilation)
# Can be set via GLSLANG_ROOT cmake variable, or found in common locations
if(NOT DEFINED GLSLANG_ROOT)
    # Check common locations
    foreach(_glslang_candidate
            "$ENV{VULKAN_SDK}"
            "/usr/local"
            "/opt/homebrew")
        if(EXISTS "${_glslang_candidate}/lib/libglslang.a" AND EXISTS "${_glslang_candidate}/include/glslang")
            set(GLSLANG_ROOT "${_glslang_candidate}")
            break()
        endif()
    endforeach()
endif()

if(GLSLANG_ROOT AND EXISTS "${GLSLANG_ROOT}/lib/libglslang.a" AND EXISTS "${GLSLANG_ROOT}/include/glslang")
    message(STATUS "Found glslang: ${GLSLANG_ROOT}")
    list(APPEND PLACEBO_MESON_OPTIONS -Dglslang=enabled "-Dvulkan-sdk=${GLSLANG_ROOT}" -Dprefer_static=true)
    set(GLSLANG_FOUND TRUE)
else()
    message(STATUS "glslang not found, shader compilation disabled (set GLSLANG_ROOT to enable)")
    list(APPEND PLACEBO_MESON_OPTIONS -Dglslang=disabled)
    set(GLSLANG_FOUND FALSE)
endif()

# Platform-specific GPU backend configuration
if(APPLE)
    # macOS: Vulkan via MoltenVK
    # MoltenVK can be provided via:
    # 1. MOLTENVK_ROOT cmake variable
    # 2. VULKAN_SDK environment variable  
    # 3. Homebrew installation
    # 4. Local macos_build_tools directory
    if(NOT DEFINED MOLTENVK_ROOT)
        if(DEFINED ENV{VULKAN_SDK})
            set(MOLTENVK_ROOT "$ENV{VULKAN_SDK}")
        elseif(EXISTS "/opt/homebrew/lib/libMoltenVK.a")
            set(MOLTENVK_ROOT "/opt/homebrew")
            set(MOLTENVK_INCLUDE_DIR "/opt/homebrew/include")
            set(MOLTENVK_LIBRARY "/opt/homebrew/lib/libMoltenVK.a")
        elseif(EXISTS "/usr/local/lib/libMoltenVK.a")
            set(MOLTENVK_ROOT "/usr/local")
            set(MOLTENVK_INCLUDE_DIR "/usr/local/include")
            set(MOLTENVK_LIBRARY "/usr/local/lib/libMoltenVK.a")
        elseif(EXISTS "$ENV{HOME}/macos_build_tools/MoltenVK/MoltenVK/include/vulkan/vulkan.h")
            set(MOLTENVK_ROOT "$ENV{HOME}/macos_build_tools/MoltenVK/MoltenVK")
        endif()
    endif()

    if(MOLTENVK_ROOT AND NOT MOLTENVK_INCLUDE_DIR)
        # Standard MoltenVK SDK layout
        if(EXISTS "${MOLTENVK_ROOT}/include/vulkan/vulkan.h")
            set(MOLTENVK_INCLUDE_DIR "${MOLTENVK_ROOT}/include")
        elseif(EXISTS "${MOLTENVK_ROOT}/MoltenVK/include/vulkan/vulkan.h")
            set(MOLTENVK_INCLUDE_DIR "${MOLTENVK_ROOT}/MoltenVK/include")
        endif()
    endif()

    if(MOLTENVK_ROOT AND NOT MOLTENVK_LIBRARY)
        # Find the static library
        if(EXISTS "${MOLTENVK_ROOT}/lib/libMoltenVK.a")
            set(MOLTENVK_LIBRARY "${MOLTENVK_ROOT}/lib/libMoltenVK.a")
        elseif(EXISTS "${MOLTENVK_ROOT}/static/MoltenVK.xcframework/macos-arm64_x86_64/libMoltenVK.a")
            set(MOLTENVK_LIBRARY "${MOLTENVK_ROOT}/static/MoltenVK.xcframework/macos-arm64_x86_64/libMoltenVK.a")
        elseif(EXISTS "${MOLTENVK_ROOT}/MoltenVK/static/MoltenVK.xcframework/macos-arm64_x86_64/libMoltenVK.a")
            set(MOLTENVK_LIBRARY "${MOLTENVK_ROOT}/MoltenVK/static/MoltenVK.xcframework/macos-arm64_x86_64/libMoltenVK.a")
        endif()
    endif()

    if(MOLTENVK_INCLUDE_DIR AND MOLTENVK_LIBRARY)
        message(STATUS "Found MoltenVK: ${MOLTENVK_ROOT}")
        message(STATUS "  Include: ${MOLTENVK_INCLUDE_DIR}")
        message(STATUS "  Library: ${MOLTENVK_LIBRARY}")
        list(APPEND PLACEBO_MESON_OPTIONS -Dvulkan=enabled -Dopengl=disabled -Dd3d11=disabled)
    else()
        message(WARNING "MoltenVK not found, libplacebo disabled. Set MOLTENVK_ROOT or install Vulkan SDK.")
        set(SUNSHINE_PLACEBO_AVAILABLE FALSE CACHE BOOL "libplacebo is available" FORCE)
        return()
    endif()

elseif(WIN32)
    # Windows: Vulkan or D3D11
    list(APPEND PLACEBO_MESON_OPTIONS -Dvulkan=enabled -Dopengl=disabled -Dd3d11=disabled)
    
elseif(UNIX)
    # Linux: Vulkan
    find_package(Vulkan QUIET)
    if(NOT Vulkan_FOUND)
        message(WARNING "Vulkan not found, libplacebo disabled")
        set(SUNSHINE_PLACEBO_AVAILABLE FALSE CACHE BOOL "libplacebo is available" FORCE)
        return()
    endif()
    list(APPEND PLACEBO_MESON_OPTIONS -Dvulkan=enabled -Dopengl=disabled -Dd3d11=disabled)
endif()

# Set up environment for meson build
set(PLACEBO_ENV
    ${CMAKE_COMMAND} -E env
    "CC=${CMAKE_C_COMPILER}"
    "CXX=${CMAKE_CXX_COMPILER}"
)

if(DEFINED CMAKE_OSX_SYSROOT AND NOT CMAKE_OSX_SYSROOT STREQUAL "")
    list(APPEND PLACEBO_ENV "SDKROOT=${CMAKE_OSX_SYSROOT}")
endif()

# Add Vulkan include paths to compiler flags
if(APPLE AND MOLTENVK_INCLUDE_DIR)
    set(_cflags "-I${MOLTENVK_INCLUDE_DIR}")
    set(_cxxflags "-I${MOLTENVK_INCLUDE_DIR}")
    set(_ldflags "")
    
    # Add glslang paths if available
    if(GLSLANG_FOUND)
        set(_cflags "${_cflags} -I${GLSLANG_ROOT}/include")
        set(_cxxflags "${_cxxflags} -I${GLSLANG_ROOT}/include")
        set(_ldflags "-L${GLSLANG_ROOT}/lib")
    endif()
    
    list(APPEND PLACEBO_ENV "CFLAGS=${_cflags}")
    list(APPEND PLACEBO_ENV "CXXFLAGS=${_cxxflags}")
    if(_ldflags)
        list(APPEND PLACEBO_ENV "LDFLAGS=${_ldflags}")
    endif()
endif()

# Configure command
set(PLACEBO_CONFIGURE_COMMAND
    ${PLACEBO_ENV}
    "${MESON_EXECUTABLE}" setup
    "${PLACEBO_BUILD_DIR}"
    "${PLACEBO_SOURCE_DIR}"
    ${PLACEBO_MESON_OPTIONS}
)

# Build command
set(PLACEBO_BUILD_COMMAND
    ${PLACEBO_ENV}
    "${NINJA_EXECUTABLE}" -C "${PLACEBO_BUILD_DIR}"
)

# Install command
set(PLACEBO_INSTALL_COMMAND
    ${PLACEBO_ENV}
    "${NINJA_EXECUTABLE}" -C "${PLACEBO_BUILD_DIR}" install
)

ExternalProject_Add(${SUNSHINE_PLACEBO_EXTERNAL_TARGET}
    PREFIX "${PLACEBO_BUILD_ROOT}"
    SOURCE_DIR "${PLACEBO_SOURCE_DIR}"
    BINARY_DIR "${PLACEBO_BUILD_DIR}"
    CONFIGURE_COMMAND ${PLACEBO_CONFIGURE_COMMAND}
    BUILD_COMMAND ${PLACEBO_BUILD_COMMAND}
    INSTALL_COMMAND ${PLACEBO_INSTALL_COMMAND}
    BUILD_BYPRODUCTS
        "${PLACEBO_INSTALL_DIR}/lib/libplacebo.a"
    LOG_CONFIGURE ON
    LOG_BUILD ON
    LOG_INSTALL ON
    LOG_MERGED_STDOUTERR ON
    LOG_OUTPUT_ON_FAILURE ON
    DOWNLOAD_COMMAND ""
    UPDATE_COMMAND ""
    PATCH_COMMAND ""
)

set(PLACEBO_FOUND TRUE)
set(PLACEBO_INCLUDE_DIR "${PLACEBO_INSTALL_DIR}/include")
set(PLACEBO_LIBRARY "${PLACEBO_INSTALL_DIR}/lib/libplacebo.a")
set(SUNSHINE_PLACEBO_AVAILABLE TRUE CACHE BOOL "libplacebo is available" FORCE)

if(NOT TARGET Placebo::Placebo)
    add_library(Placebo::Placebo STATIC IMPORTED GLOBAL)
    set_target_properties(Placebo::Placebo PROPERTIES
        IMPORTED_LOCATION "${PLACEBO_LIBRARY}"
        INTERFACE_INCLUDE_DIRECTORIES "${PLACEBO_INCLUDE_DIR}"
    )
    # Link platform GPU libraries
    if(APPLE)
        # MoltenVK and Metal frameworks
        target_link_libraries(Placebo::Placebo INTERFACE 
            "${MOLTENVK_LIBRARY}"
            "-framework Metal"
            "-framework QuartzCore"
            "-framework CoreGraphics"
            "-framework IOSurface"
            "-framework Foundation"
        )
        target_include_directories(Placebo::Placebo INTERFACE "${MOLTENVK_INCLUDE_DIR}")
    elseif(WIN32)
        target_link_libraries(Placebo::Placebo INTERFACE vulkan-1)
    elseif(UNIX)
        target_link_libraries(Placebo::Placebo INTERFACE Vulkan::Vulkan)
    endif()
    add_dependencies(Placebo::Placebo ${SUNSHINE_PLACEBO_EXTERNAL_TARGET})
endif()

message(STATUS "libplacebo version: ${LIBPLACEBO_VERSION}")
message(STATUS "libplacebo external target: ${SUNSHINE_PLACEBO_EXTERNAL_TARGET}")
message(STATUS "libplacebo source dir: ${PLACEBO_SOURCE_DIR}")
message(STATUS "libplacebo include dir: ${PLACEBO_INCLUDE_DIR}")
