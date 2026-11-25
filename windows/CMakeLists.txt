# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(e305 LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "e305")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd4100)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the hook/build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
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
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)

# === Bundled Official MIT Microsoft ONNX Runtime (Offline AI Taggers) ===
option(E305_SKIP_ONNXRUNTIME "Skip bundling ONNX Runtime DLL" OFF)
set(E305_ONNXRUNTIME_VERSION "1.20.1")

if(NOT E305_SKIP_ONNXRUNTIME)
  string(TOLOWER "${CMAKE_SYSTEM_PROCESSOR}" _ORT_PROC)
  string(TOLOWER "${CMAKE_GENERATOR_PLATFORM}" _ORT_PLAT)
  if(_ORT_PROC MATCHES "aarch64|arm64" OR _ORT_PLAT MATCHES "arm64")
    set(_ORT_GH_ARCH "arm64")
    set(_ORT_NUGET_RID "win-arm64")
  else()
    set(_ORT_GH_ARCH "x64")
    set(_ORT_NUGET_RID "win-x64")
  endif()

  if(DEFINED ENV{LOCALAPPDATA} AND NOT "$ENV{LOCALAPPDATA}" STREQUAL "")
    file(TO_CMAKE_PATH "$ENV{LOCALAPPDATA}/e305-onnxruntime" _ORT_CACHE_DIR)
  else()
    set(_ORT_CACHE_DIR "${CMAKE_BINARY_DIR}/onnxruntime_cache")
  endif()
  file(MAKE_DIRECTORY "${_ORT_CACHE_DIR}")

  set(_ORT_ZIP_NAME "onnxruntime-win-${_ORT_GH_ARCH}-${E305_ONNXRUNTIME_VERSION}.zip")
  set(_ORT_ZIP_PATH "${_ORT_CACHE_DIR}/${_ORT_ZIP_NAME}")
  set(_ORT_ZIP_URL "https://github.com/microsoft/onnxruntime/releases/download/v${E305_ONNXRUNTIME_VERSION}/${_ORT_ZIP_NAME}")

  set(_ORT_NUGET_NAME "microsoft.ml.onnxruntime.${E305_ONNXRUNTIME_VERSION}.nupkg")
  set(_ORT_NUGET_PATH "${_ORT_CACHE_DIR}/${_ORT_NUGET_NAME}")
  set(_ORT_NUGET_URL "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/${E305_ONNXRUNTIME_VERSION}/${_ORT_NUGET_NAME}")

  set(_ORT_MIN_ARCHIVE_BYTES 1000000)
  set(_ORT_SOURCE_KIND "")

  if(EXISTS "${_ORT_ZIP_PATH}")
    file(SIZE "${_ORT_ZIP_PATH}" _ORT_ZIP_SIZE)
    if(_ORT_ZIP_SIZE GREATER _ORT_MIN_ARCHIVE_BYTES)
      set(_ORT_SOURCE_KIND "zip")
    else()
      file(REMOVE "${_ORT_ZIP_PATH}")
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
    file(DOWNLOAD "${_ORT_ZIP_URL}" "${_ORT_ZIP_PATH}"
      STATUS _ORT_DL_STATUS
      TLS_VERIFY ON
    )
    list(GET _ORT_DL_STATUS 0 _ORT_DL_CODE)
    if(_ORT_DL_CODE EQUAL 0 AND EXISTS "${_ORT_ZIP_PATH}")
      file(SIZE "${_ORT_ZIP_PATH}" _ORT_ZIP_SIZE)
      if(_ORT_ZIP_SIZE GREATER _ORT_MIN_ARCHIVE_BYTES)
        set(_ORT_SOURCE_KIND "zip")
      else()
        file(REMOVE "${_ORT_ZIP_PATH}")
      endif()
    else()
      file(REMOVE "${_ORT_ZIP_PATH}")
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

  set(_ORT_EXTRACT_DIR "${CMAKE_BINARY_DIR}/onnxruntime_extracted")
  set(_ORT_DLL_DIR "")

  if(_ORT_SOURCE_KIND STREQUAL "zip")
    file(MAKE_DIRECTORY "${_ORT_EXTRACT_DIR}")
    set(_ORT_INNER_DIR "${_ORT_EXTRACT_DIR}/onnxruntime-win-${_ORT_GH_ARCH}-${E305_ONNXRUNTIME_VERSION}")
    if(NOT EXISTS "${_ORT_INNER_DIR}/lib/onnxruntime.dll")
      execute_process(
        COMMAND "${CMAKE_COMMAND}" -E tar xf "${_ORT_ZIP_PATH}"
        WORKING_DIRECTORY "${_ORT_EXTRACT_DIR}"
        RESULT_VARIABLE _ORT_TAR_RC
      )
    else()
      set(_ORT_TAR_RC 0)
    endif()
    if(_ORT_TAR_RC EQUAL 0 AND EXISTS "${_ORT_INNER_DIR}/lib/onnxruntime.dll")
      set(_ORT_DLL_DIR "${_ORT_INNER_DIR}/lib")
    else()
      message(WARNING "e305: Failed to extract ONNX Runtime archive ${_ORT_ZIP_PATH}; skipping bundled ONNX Runtime.")
    endif()
  elseif(_ORT_SOURCE_KIND STREQUAL "nupkg")
    file(MAKE_DIRECTORY "${_ORT_EXTRACT_DIR}")
    set(_ORT_NUGET_DLL "${_ORT_EXTRACT_DIR}/runtimes/${_ORT_NUGET_RID}/native/onnxruntime.dll")
    if(NOT EXISTS "${_ORT_NUGET_DLL}")
      execute_process(
        COMMAND "${CMAKE_COMMAND}" -E tar xf "${_ORT_NUGET_PATH}"
          "runtimes/${_ORT_NUGET_RID}/native/onnxruntime.dll"
          "runtimes/${_ORT_NUGET_RID}/native/onnxruntime_providers_shared.dll"
        WORKING_DIRECTORY "${_ORT_EXTRACT_DIR}"
        RESULT_VARIABLE _ORT_TAR_RC
      )
    else()
      set(_ORT_TAR_RC 0)
    endif()
    if(_ORT_TAR_RC EQUAL 0 AND EXISTS "${_ORT_NUGET_DLL}")
      set(_ORT_DLL_DIR "${_ORT_EXTRACT_DIR}/runtimes/${_ORT_NUGET_RID}/native")
    else()
      message(WARNING "e305: Failed to extract ONNX Runtime NuGet package ${_ORT_NUGET_PATH}; skipping bundled ONNX Runtime.")
    endif()
  else()
    message(WARNING "e305: Could not download ONNX Runtime ${E305_ONNXRUNTIME_VERSION}. Local ONNX AI tagging will fall back to system onnxruntime.dll if installed.")
  endif()

  if(NOT _ORT_DLL_DIR STREQUAL "")
    set(_ORT_INSTALL_DLLS "${_ORT_DLL_DIR}/onnxruntime.dll")
    if(EXISTS "${_ORT_DLL_DIR}/onnxruntime_providers_shared.dll")
      list(APPEND _ORT_INSTALL_DLLS "${_ORT_DLL_DIR}/onnxruntime_providers_shared.dll")
    endif()
    install(FILES ${_ORT_INSTALL_DLLS}
      DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
      COMPONENT Runtime
    )
  endif()
endif()
