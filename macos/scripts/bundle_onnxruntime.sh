#!/usr/bin/env bash
# ==============================================================================
# Bundle Official MIT Microsoft ONNX Runtime (libonnxruntime.dylib) for macOS
# ==============================================================================
#
# Purpose:
#   Downloads and caches official MIT-licensed Microsoft ONNX Runtime 1.20.1
#   (universal2 arm64 + x86_64) and copies `libonnxruntime.dylib` into the macOS
#   app bundle's `Contents/Frameworks/` directory so offline HuggingFace ONNX
#   AI taggers (WD14, Z3D-E621, EVA02, JTP-3) work natively via Dart FFI.
#
# How to wire into Xcode (macos/Runner.xcodeproj):
#   1. Open `macos/Runner.xcworkspace` in Xcode.
#   2. Select the `Runner` target -> Build Phases -> "+" -> New Run Script Phase.
#   3. Place it after "Embed Frameworks" (or before "Code Sign") and set:
#        "${SRCROOT}/scripts/bundle_onnxruntime.sh"
#   4. Alternatively, run standalone before packaging:
#        ./macos/scripts/bundle_onnxruntime.sh build/macos/Build/Products/Release/e305.app/Contents/Frameworks
#
# Sources (tried in order, both 100% MIT-licensed official Microsoft releases):
#   1. GitHub Releases: onnxruntime-osx-universal2-1.20.1.tgz
#   2. NuGet Registry:  microsoft.ml.onnxruntime.1.20.1.nupkg
#      (combines osx-arm64 + osx-x64 via `lipo` when both are present)
# ==============================================================================

set -euo pipefail

ORT_VERSION="${E305_ONNXRUNTIME_VERSION:-1.20.1}"
CACHE_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/e305-onnxruntime"
STAGE_DIR="${CACHE_DIR}/macos-universal2-${ORT_VERSION}"
DYLIB_STAGED="${STAGE_DIR}/libonnxruntime.dylib"

# Determine destination Frameworks directory (CLI arg or Xcode build env).
if [[ $# -ge 1 && -n "${1}" ]]; then
  DEST_FRAMEWORKS_DIR="${1}"
elif [[ -n "${BUILT_PRODUCTS_DIR:-}" && -n "${FRAMEWORKS_FOLDER_PATH:-}" ]]; then
  DEST_FRAMEWORKS_DIR="${BUILT_PRODUCTS_DIR}/${FRAMEWORKS_FOLDER_PATH}"
else
  echo "Usage: $0 <path/to/e305.app/Contents/Frameworks>" >&2
  echo "  (Or invoke automatically from an Xcode Run Script Build Phase.)" >&2
  exit 1
fi

mkdir -p "${CACHE_DIR}" "${STAGE_DIR}"

if [[ ! -s "${DYLIB_STAGED}" ]]; then
  TGZ_NAME="onnxruntime-osx-universal2-${ORT_VERSION}.tgz"
  TGZ_PATH="${CACHE_DIR}/${TGZ_NAME}"
  TGZ_URL="https://github.com/microsoft/onnxruntime/releases/download/v${ORT_VERSION}/${TGZ_NAME}"

  NUGET_NAME="microsoft.ml.onnxruntime.${ORT_VERSION}.nupkg"
  NUGET_PATH="${CACHE_DIR}/${NUGET_NAME}"
  NUGET_URL="https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/${ORT_VERSION}/${NUGET_NAME}"

  WORK_DIR="$(mktemp -d)"
  trap 'rm -rf "${WORK_DIR}"' EXIT

  if [[ ! -s "${TGZ_PATH}" ]]; then
    echo "e305: Attempting GitHub download of ${TGZ_NAME}..."
    if ! curl -fsSL --retry 2 -o "${TGZ_PATH}" "${TGZ_URL}"; then
      rm -f "${TGZ_PATH}"
    fi
  fi

  if [[ -s "${TGZ_PATH}" ]]; then
    tar -xzf "${TGZ_PATH}" -C "${WORK_DIR}"
    FOUND_DYLIB="$(find "${WORK_DIR}" -name 'libonnxruntime.*.dylib' -type f | head -n 1 || true)"
    if [[ -z "${FOUND_DYLIB}" ]]; then
      FOUND_DYLIB="$(find "${WORK_DIR}" -name 'libonnxruntime.dylib' -type f | head -n 1 || true)"
    fi
    if [[ -n "${FOUND_DYLIB}" ]]; then
      cp -f "${FOUND_DYLIB}" "${DYLIB_STAGED}"
    fi
  fi

  if [[ ! -s "${DYLIB_STAGED}" ]]; then
    if [[ ! -s "${NUGET_PATH}" ]]; then
      echo "e305: Fetching official MIT NuGet package ${NUGET_NAME}..."
      curl -fsSL --retry 2 -o "${NUGET_PATH}" "${NUGET_URL}"
    fi
    unzip -oq "${NUGET_PATH}" \
      "runtimes/osx-arm64/native/libonnxruntime.dylib" \
      "runtimes/osx-x64/native/libonnxruntime.dylib" \
      -d "${WORK_DIR}"
    ARM64_DYLIB="${WORK_DIR}/runtimes/osx-arm64/native/libonnxruntime.dylib"
    X64_DYLIB="${WORK_DIR}/runtimes/osx-x64/native/libonnxruntime.dylib"
    if command -v lipo >/dev/null 2>&1 && [[ -s "${ARM64_DYLIB}" && -s "${X64_DYLIB}" ]]; then
      lipo -create "${ARM64_DYLIB}" "${X64_DYLIB}" -output "${DYLIB_STAGED}"
    elif [[ "$(uname -m)" == "arm64" && -s "${ARM64_DYLIB}" ]]; then
      cp -f "${ARM64_DYLIB}" "${DYLIB_STAGED}"
    elif [[ -s "${X64_DYLIB}" ]]; then
      cp -f "${X64_DYLIB}" "${DYLIB_STAGED}"
    else
      echo "e305: Failed to extract libonnxruntime.dylib for macOS." >&2
      exit 1
    fi
  fi

  if command -v install_name_tool >/dev/null 2>&1; then
    install_name_tool -id "@rpath/libonnxruntime.dylib" "${DYLIB_STAGED}" || true
  fi
fi

mkdir -p "${DEST_FRAMEWORKS_DIR}"
cp -f "${DYLIB_STAGED}" "${DEST_FRAMEWORKS_DIR}/libonnxruntime.dylib"

# Re-sign inside Xcode builds so nested dylibs don't invalidate the app signature
# after install_name_tool modifies the install name.
if command -v codesign >/dev/null 2>&1; then
  if [[ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" && "${EXPANDED_CODE_SIGN_IDENTITY}" != "-" ]]; then
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" \
      --timestamp=none \
      "${DEST_FRAMEWORKS_DIR}/libonnxruntime.dylib"
  elif [[ -n "${BUILT_PRODUCTS_DIR:-}" && "${CODE_SIGNING_ALLOWED:-YES}" != "NO" ]]; then
    codesign --force --sign - \
      --timestamp=none \
      "${DEST_FRAMEWORKS_DIR}/libonnxruntime.dylib"
  fi
fi

echo "e305: Bundled libonnxruntime.dylib (${ORT_VERSION}) into ${DEST_FRAMEWORKS_DIR}"
