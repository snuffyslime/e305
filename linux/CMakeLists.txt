# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "e305")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
set(APPLICATION_ID "org.snuffyslime.e305")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(LIBSECRET IMPORTED_TARGET libsecret-1)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endforeach(bundled_library)

# Copy the native assets provided by the hook/build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# === Bundled Official MIT Microsoft ONNX Runtime (Offline AI Taggers) ===
option(E305_SKIP_ONNXRUNTIME "Skip bundling ONNX Runtime shared library" OFF)
set(E305_ONNXRUNTIME_VERSION "1.20.1")

if(NOT E305_SKIP_ONNXRUNTIME)
  string(TOLOWER "${CMAKE_SYSTEM_PROCESSOR}" _ORT_PROC)
  if(_ORT_PROC MATCHES "aarch64|arm64")
    set(_ORT_GH_ARCH "aarch64")
    set(_ORT_NUGET_RID "linux-arm64")
  else()
    set(_ORT_GH_ARCH "x64")
    set(_ORT_NUGET_RID "linux-x64")
  endif()

  if(DEFINED ENV{XDG_CACHE_HOME} AND NOT "$ENV{XDG_CACHE_HOME}" STREQUAL "")
    set(_ORT_CACHE_DIR "$ENV{XDG_CACHE_HOME}/e305-onnxruntime")
  elseif(DEFINED ENV{HOME} AND NOT "$ENV{HOME}" STREQUAL "")
    set(_ORT_CACHE_DIR "$ENV{HOME}/.cache/e305-onnxruntime")
  else()
    set(_ORT_CACHE_DIR "${CMAKE_BINARY_DIR}/onnxruntime_cache")
  endif()
  file(MAKE_DIRECTORY "${_ORT_CACHE_DIR}")

  set(_ORT_TGZ_NAME "onnxruntime-linux-${_ORT_GH_ARCH}-${E305_ONNXRUNTIME_VERSION}.tgz")
  set(_ORT_TGZ_PATH "${_ORT_CACHE_DIR}/${_ORT_TGZ_NAME}")
  set(_ORT_TGZ_URL "https://github.com/microsoft/onnxruntime/releases/download/v${E305_ONNXRUNTIME_VERSION}/${_ORT_TGZ_NAME}")

  set(_ORT_NUGET_NAME "microsoft.ml.onnxruntime.${E305_ONNXRUNTIME_VERSION}.nupkg")
  set(_ORT_NUGET_PATH "${_ORT_CACHE_DIR}/${_ORT_NUGET_NAME}")
  set(_ORT_NUGET_URL "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/${E305_ONNXRUNTIME_VERSION}/${_ORT_NUGET_NAME}")

  set(_ORT_MIN_ARCHIVE_BYTES 1000000)
  set(_ORT_SOURCE_KIND "")

  if(EXISTS "${_ORT_TGZ_PATH}")
    file(SIZE "${_ORT_TGZ_PATH}" _ORT_TGZ_SIZE)
    if(_ORT_TGZ_SIZE GREATER _ORT_MIN_ARCHIVE_BYTES)
      set(_ORT_SOURCE_KIND "tgz")
    else()
      file(REMOVE "${_ORT_TGZ_PATH}")
    endif()
  endif()

  if(_ORT_SOURCE_KIND STREQUAL "" AND EXISTS "${_ORT_NUGET_PATH}")
    file(SIZE "${_ORT_NUGET_PATH}" _ORT_NUGET_SIZE)
    if(_ORT_NUGET_SIZE GREATER _ORT_MIN_ARCHIVE_BYTES)
      set(_ORT_SOURCE_KIND "nupkg")
    else()
      file(REMOVE "${_ORT_NUGET_PATH}")
    endif()
  endif()

  if(_ORT_SOURCE_KIND STREQUAL "")
    message(STATUS "e305: Downloading MIT ONNX Runtime ${E305_ONNXRUNTIME_VERSION} (${_ORT_NUGET_RID})...")
    file(DOWNLOAD "${_ORT_TGZ_URL}" "${_ORT_TGZ_PATH}"
      STATUS _ORT_DL_STATUS
      TLS_VERIFY ON
    )
    list(GET _ORT_DL_STATUS 0 _ORT_DL_CODE)
    if(_ORT_DL_CODE EQUAL 0 AND EXISTS "${_ORT_TGZ_PATH}")
      file(SIZE "${_ORT_TGZ_PATH}" _ORT_TGZ_SIZE)
      if(_ORT_TGZ_SIZE GREATER _ORT_MIN_ARCHIVE_BYTES)
        set(_ORT_SOURCE_KIND "tgz")
      else()
        file(REMOVE "${_ORT_TGZ_PATH}")
      endif()
    else()
      file(REMOVE "${_ORT_TGZ_PATH}")
    endif()
  endif()

  if(_ORT_SOURCE_KIND STREQUAL "")
    message(STATUS "e305: GitHub release unavailable; fetching official MIT NuGet package for ONNX Runtime ${E305_ONNXRUNTIME_VERSION}...")
    file(DOWNLOAD "${_ORT_NUGET_URL}" "${_ORT_NUGET_PATH}"
      STATUS _ORT_NUGET_STATUS
      TLS_VERIFY ON
    )
    list(GET _ORT_NUGET_STATUS 0 _ORT_NUGET_CODE)
    if(_ORT_NUGET_CODE EQUAL 0 AND EXISTS "${_ORT_NUGET_PATH}")
      file(SIZE "${_ORT_NUGET_PATH}" _ORT_NUGET_SIZE)
      if(_ORT_NUGET_SIZE GREATER _ORT_MIN_ARCHIVE_BYTES)
        set(_ORT_SOURCE_KIND "nupkg")
      else()
        file(REMOVE "${_ORT_NUGET_PATH}")
      endif()
    else()
      file(REMOVE "${_ORT_NUGET_PATH}")
    endif()
  endif()

  set(_ORT_STAGE_DIR "${CMAKE_BINARY_DIR}/onnxruntime_stage")
  set(_ORT_STAGE_LIB_DIR "${_ORT_STAGE_DIR}/lib")
  set(_ORT_EXTRACT_DIR "${CMAKE_BINARY_DIR}/onnxruntime_extracted")
  set(_ORT_READY FALSE)

  if(_ORT_SOURCE_KIND STREQUAL "tgz")
    file(MAKE_DIRECTORY "${_ORT_EXTRACT_DIR}")
    set(_ORT_INNER_DIR "${_ORT_EXTRACT_DIR}/onnxruntime-linux-${_ORT_GH_ARCH}-${E305_ONNXRUNTIME_VERSION}")
    if(NOT EXISTS "${_ORT_INNER_DIR}/lib/libonnxruntime.so.${E305_ONNXRUNTIME_VERSION}")
      execute_process(
        COMMAND "${CMAKE_COMMAND}" -E tar xzf "${_ORT_TGZ_PATH}"
        WORKING_DIRECTORY "${_ORT_EXTRACT_DIR}"
        RESULT_VARIABLE _ORT_TAR_RC
      )
    else()
      set(_ORT_TAR_RC 0)
    endif()
    if(_ORT_TAR_RC EQUAL 0 AND EXISTS "${_ORT_INNER_DIR}/lib/libonnxruntime.so.${E305_ONNXRUNTIME_VERSION}")
      file(MAKE_DIRECTORY "${_ORT_STAGE_LIB_DIR}")
      file(COPY
        "${_ORT_INNER_DIR}/lib/libonnxruntime.so.${E305_ONNXRUNTIME_VERSION}"
        DESTINATION "${_ORT_STAGE_LIB_DIR}"
      )
      execute_process(COMMAND "${CMAKE_COMMAND}" -E create_symlink
        "libonnxruntime.so.${E305_ONNXRUNTIME_VERSION}"
        "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so.1"
      )
      execute_process(COMMAND "${CMAKE_COMMAND}" -E create_symlink
        "libonnxruntime.so.1"
        "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so"
      )
      if(EXISTS "${_ORT_INNER_DIR}/lib/libonnxruntime_providers_shared.so")
        file(COPY "${_ORT_INNER_DIR}/lib/libonnxruntime_providers_shared.so"
          DESTINATION "${_ORT_STAGE_LIB_DIR}"
        )
      endif()
      set(_ORT_READY TRUE)
    else()
      message(WARNING "e305: Failed to extract ONNX Runtime tarball ${_ORT_TGZ_PATH}; skipping bundled ONNX Runtime.")
    endif()
  elseif(_ORT_SOURCE_KIND STREQUAL "nupkg")
    file(MAKE_DIRECTORY "${_ORT_EXTRACT_DIR}")
    set(_ORT_NUGET_SO "${_ORT_EXTRACT_DIR}/runtimes/${_ORT_NUGET_RID}/native/libonnxruntime.so")
    if(NOT EXISTS "${_ORT_NUGET_SO}")
      execute_process(
        COMMAND "${CMAKE_COMMAND}" -E tar xf "${_ORT_NUGET_PATH}"
          "runtimes/${_ORT_NUGET_RID}/native/libonnxruntime.so"
          "runtimes/${_ORT_NUGET_RID}/native/libonnxruntime_providers_shared.so"
          "build/native/include/onnxruntime_c_api.h"
        WORKING_DIRECTORY "${_ORT_EXTRACT_DIR}"
        RESULT_VARIABLE _ORT_TAR_RC
      )
    else()
      set(_ORT_TAR_RC 0)
    endif()
    if(_ORT_TAR_RC EQUAL 0 AND EXISTS "${_ORT_NUGET_SO}")
      file(MAKE_DIRECTORY "${_ORT_STAGE_LIB_DIR}")
      configure_file(
        "${_ORT_NUGET_SO}"
        "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so.${E305_ONNXRUNTIME_VERSION}"
        COPYONLY
      )
      execute_process(COMMAND "${CMAKE_COMMAND}" -E create_symlink
        "libonnxruntime.so.${E305_ONNXRUNTIME_VERSION}"
        "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so.1"
      )
      execute_process(COMMAND "${CMAKE_COMMAND}" -E create_symlink
        "libonnxruntime.so.1"
        "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so"
      )
      set(_ORT_NUGET_PROV "${_ORT_EXTRACT_DIR}/runtimes/${_ORT_NUGET_RID}/native/libonnxruntime_providers_shared.so")
      if(EXISTS "${_ORT_NUGET_PROV}")
        configure_file(
          "${_ORT_NUGET_PROV}"
          "${_ORT_STAGE_LIB_DIR}/libonnxruntime_providers_shared.so"
          COPYONLY
        )
      endif()
      set(_ORT_READY TRUE)
    else()
      message(WARNING "e305: Failed to extract ONNX Runtime NuGet package ${_ORT_NUGET_PATH}; skipping bundled ONNX Runtime.")
    endif()
  else()
    message(WARNING "e305: Could not download ONNX Runtime ${E305_ONNXRUNTIME_VERSION}. Local ONNX AI tagging will fall back to system libonnxruntime.so if installed.")
  endif()

  if(_ORT_READY)
    set(_ORT_INSTALL_FILES
      "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so.${E305_ONNXRUNTIME_VERSION}"
      "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so.1"
      "${_ORT_STAGE_LIB_DIR}/libonnxruntime.so"
    )
    if(EXISTS "${_ORT_STAGE_LIB_DIR}/libonnxruntime_providers_shared.so")
      list(APPEND _ORT_INSTALL_FILES "${_ORT_STAGE_LIB_DIR}/libonnxruntime_providers_shared.so")
    endif()
    install(FILES ${_ORT_INSTALL_FILES}
      DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
      COMPONENT Runtime
    )
  endif()
endif()
