#include "flutter_window.h"

#include <windows.h>
#include <netlistmgr.h>
#include <ocidl.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincred.h>
#include <wininet.h>

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <cwctype>
#include <iterator>
#include <new>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

namespace {

// Posted by NetworkEventSink whenever connectivity / cost changes.
constexpr UINT kNetworkChangedMessage = WM_APP + 0x305;
// Shell_NotifyIcon callback message for the tray icon.
constexpr UINT kTrayCallbackMessage = WM_APP + 0x306;
constexpr UINT kTrayIconId = 0x305;
constexpr char kNotificationsChannelName[] =
    "org.snuffyslime.e305/notifications";

constexpr DWORD kInternetConnectivityMask =
    static_cast<DWORD>(NLM_CONNECTIVITY_IPV4_INTERNET) |
    static_cast<DWORD>(NLM_CONNECTIVITY_IPV6_INTERNET);
constexpr DWORD kMeteredCostMask =
    static_cast<DWORD>(NLM_CONNECTION_COST_FIXED) |
    static_cast<DWORD>(NLM_CONNECTION_COST_VARIABLE) |
    static_cast<DWORD>(NLM_CONNECTION_COST_ROAMING) |
    static_cast<DWORD>(NLM_CONNECTION_COST_OVERDATALIMIT);

constexpr char kSecureStorageChannelName[] =
    "org.snuffyslime.e305/secure_storage";
constexpr char kStorageChannelName[] = "org.snuffyslime.e305/storage";
constexpr char kNetworkStatusChannelName[] =
    "org.snuffyslime.e305/network_status";
constexpr char kShareChannelName[] = "org.snuffyslime.e305/share";
constexpr wchar_t kCredentialTargetPrefix[] = L"org.snuffyslime.e305/";
constexpr wchar_t kCredentialEnumFilter[] = L"org.snuffyslime.e305/*";
constexpr size_t kMaxSecretKeyLength = 256;

template <typename T>
class ScopedComPtr {
 public:
  ScopedComPtr() = default;
  ~ScopedComPtr() { Reset(); }
  ScopedComPtr(const ScopedComPtr&) = delete;
  ScopedComPtr& operator=(const ScopedComPtr&) = delete;

  T** Put() {
    Reset();
    return &ptr_;
  }
  T* Get() const { return ptr_; }
  T* operator->() const { return ptr_; }
  explicit operator bool() const { return ptr_ != nullptr; }

  void Reset() {
    if (ptr_ != nullptr) {
      ptr_->Release();
      ptr_ = nullptr;
    }
  }

 private:
  T* ptr_ = nullptr;
};

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int target_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
      static_cast<int>(utf8.size()), nullptr, 0);
  if (target_length <= 0) {
    return std::wstring();
  }
  std::wstring wide(static_cast<size_t>(target_length), L'\0');
  const int converted = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
      static_cast<int>(utf8.size()), wide.data(), target_length);
  if (converted <= 0) {
    return std::wstring();
  }
  return wide;
}

bool IsValidSecretKey(const std::string& key) {
  if (key.empty() || key.size() > kMaxSecretKeyLength) {
    return false;
  }
  for (unsigned char ch : key) {
    if (!std::isspace(ch)) {
      return true;
    }
  }
  return false;
}

const std::string* LookupStringArg(const flutter::EncodableValue* args,
                                   const char* field) {
  if (args == nullptr) return nullptr;
  const auto* map = std::get_if<flutter::EncodableMap>(args);
  if (map == nullptr) return nullptr;
  const auto it = map->find(flutter::EncodableValue(field));
  if (it == map->end()) return nullptr;
  return std::get_if<std::string>(&it->second);
}

std::string MimeTypeForPath(const std::string& path) {
  const size_t dot = path.find_last_of('.');
  if (dot == std::string::npos || dot + 1 >= path.size()) {
    return "application/octet-stream";
  }
  std::string ext = path.substr(dot + 1);
  std::transform(ext.begin(), ext.end(), ext.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  if (ext == "png") return "image/png";
  if (ext == "jpg" || ext == "jpeg") return "image/jpeg";
  if (ext == "gif") return "image/gif";
  if (ext == "webp") return "image/webp";
  if (ext == "mp4") return "video/mp4";
  if (ext == "webm") return "video/webm";
  return "application/octet-stream";
}

std::optional<flutter::EncodableMap> BuildPickedMediaMap(IShellItem* item) {
  if (item == nullptr) return std::nullopt;
  PWSTR path_wide = nullptr;
  if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path_wide)) ||
      path_wide == nullptr) {
    return std::nullopt;
  }
  const std::string path_utf8 = Utf8FromUtf16(path_wide);

  int64_t size_bytes = 0;
  WIN32_FILE_ATTRIBUTE_DATA file_info = {};
  if (::GetFileAttributesExW(path_wide, GetFileExInfoStandard, &file_info)) {
    size_bytes = (static_cast<int64_t>(file_info.nFileSizeHigh) << 32) |
                 static_cast<int64_t>(file_info.nFileSizeLow);
  }
  ::CoTaskMemFree(path_wide);

  if (path_utf8.empty()) return std::nullopt;

  std::string name_utf8;
  PWSTR name_wide = nullptr;
  if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY, &name_wide)) &&
      name_wide != nullptr) {
    name_utf8 = Utf8FromUtf16(name_wide);
    ::CoTaskMemFree(name_wide);
  }
  if (name_utf8.empty()) {
    const size_t sep = path_utf8.find_last_of("\\/");
    name_utf8 =
        (sep == std::string::npos) ? path_utf8 : path_utf8.substr(sep + 1);
  }

  flutter::EncodableMap map;
  map[flutter::EncodableValue("path")] = flutter::EncodableValue(path_utf8);
  map[flutter::EncodableValue("name")] = flutter::EncodableValue(name_utf8);
  map[flutter::EncodableValue("size")] = flutter::EncodableValue(size_bytes);
  map[flutter::EncodableValue("mimeType")] =
      flutter::EncodableValue(MimeTypeForPath(path_utf8));
  return map;
}

bool IsCredentialServiceUnavailable(DWORD err) {
  return err == ERROR_NO_SUCH_LOGON_SESSION || err == ERROR_NOT_SUPPORTED ||
         err == RPC_S_SERVER_UNAVAILABLE;
}

void HandleSecureStorageCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const flutter::EncodableValue* args = call.arguments();

  if (method == "read") {
    const std::string* key = LookupStringArg(args, "key");
    if (key == nullptr || !IsValidSecretKey(*key)) {
      result->Error("INVALID_ARGS", "Missing or invalid key.");
      return;
    }
    const std::wstring target =
        std::wstring(kCredentialTargetPrefix) + Utf16FromUtf8(*key);
    PCREDENTIALW cred = nullptr;
    if (!::CredReadW(target.c_str(), CRED_TYPE_GENERIC, 0, &cred)) {
      const DWORD err = ::GetLastError();
      if (err == ERROR_NOT_FOUND) {
        result->Success();
      } else {
        result->Error(
            IsCredentialServiceUnavailable(err) ? "SECURE_STORAGE_UNAVAILABLE"
                                                : "SECURE_STORAGE_ERROR",
            "Windows Credential Manager read failed (code " +
                std::to_string(err) + ").");
      }
      return;
    }
    std::string value;
    if (cred->CredentialBlob != nullptr && cred->CredentialBlobSize > 0) {
      value.assign(reinterpret_cast<const char*>(cred->CredentialBlob),
                   static_cast<size_t>(cred->CredentialBlobSize));
    }
    ::CredFree(cred);
    result->Success(flutter::EncodableValue(value));
    return;
  }

  if (method == "write") {
    const std::string* key = LookupStringArg(args, "key");
    const std::string* value = LookupStringArg(args, "value");
    if (key == nullptr || !IsValidSecretKey(*key) || value == nullptr) {
      result->Error("INVALID_ARGS", "Missing or invalid key or value.");
      return;
    }
    if (value->size() > static_cast<size_t>(CRED_MAX_CREDENTIAL_BLOB_SIZE)) {
      result->Error("INVALID_ARGS",
                    "Secret value exceeds Windows Credential Manager limit.");
      return;
    }
    std::wstring target =
        std::wstring(kCredentialTargetPrefix) + Utf16FromUtf8(*key);
    std::wstring username = Utf16FromUtf8(*key);
    std::wstring comment = L"e305 Secure Storage";

    CREDENTIALW cred = {};
    cred.Type = CRED_TYPE_GENERIC;
    cred.TargetName = target.data();
    cred.UserName = username.data();
    cred.Comment = comment.data();
    cred.CredentialBlobSize = static_cast<DWORD>(value->size());
    cred.CredentialBlob =
        value->empty()
            ? nullptr
            : reinterpret_cast<LPBYTE>(const_cast<char*>(value->data()));
    cred.Persist = CRED_PERSIST_LOCAL_MACHINE;

    if (!::CredWriteW(&cred, 0)) {
      const DWORD err = ::GetLastError();
      result->Error(
          IsCredentialServiceUnavailable(err) ? "SECURE_STORAGE_UNAVAILABLE"
                                              : "SECURE_STORAGE_ERROR",
          "Windows Credential Manager write failed (code " +
              std::to_string(err) + ").");
      return;
    }
    result->Success();
    return;
  }

  if (method == "delete") {
    const std::string* key = LookupStringArg(args, "key");
    if (key == nullptr || !IsValidSecretKey(*key)) {
      result->Error("INVALID_ARGS", "Missing or invalid key.");
      return;
    }
    const std::wstring target =
        std::wstring(kCredentialTargetPrefix) + Utf16FromUtf8(*key);
    if (!::CredDeleteW(target.c_str(), CRED_TYPE_GENERIC, 0)) {
      const DWORD err = ::GetLastError();
      if (err != ERROR_NOT_FOUND) {
        result->Error(
            IsCredentialServiceUnavailable(err) ? "SECURE_STORAGE_UNAVAILABLE"
                                                : "SECURE_STORAGE_ERROR",
            "Windows Credential Manager delete failed (code " +
                std::to_string(err) + ").");
        return;
      }
    }
    result->Success();
    return;
  }

  if (method == "deleteAll") {
    DWORD count = 0;
    PCREDENTIALW* creds = nullptr;
    if (!::CredEnumerateW(kCredentialEnumFilter, 0, &count, &creds)) {
      const DWORD err = ::GetLastError();
      if (err == ERROR_NOT_FOUND) {
        result->Success();
      } else {
        result->Error(
            IsCredentialServiceUnavailable(err) ? "SECURE_STORAGE_UNAVAILABLE"
                                                : "SECURE_STORAGE_ERROR",
            "Windows Credential Manager deleteAll failed (code " +
                std::to_string(err) + ").");
      }
      return;
    }
    for (DWORD i = 0; i < count; ++i) {
      if (creds[i] != nullptr && creds[i]->Type == CRED_TYPE_GENERIC &&
          creds[i]->TargetName != nullptr) {
        ::CredDeleteW(creds[i]->TargetName, CRED_TYPE_GENERIC, 0);
      }
    }
    ::CredFree(creds);
    result->Success();
    return;
  }

  result->NotImplemented();
}

void HandleStorageCall(
    HWND owner_hwnd,
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();

  if (method == "pickDirectory") {
    ScopedComPtr<IFileOpenDialog> dialog;
    HRESULT hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_ALL,
                                    IID_IFileOpenDialog,
                                    reinterpret_cast<void**>(dialog.Put()));
    if (FAILED(hr) || !dialog) {
      result->Error("PICKER_ERROR", "Could not initialize folder picker.");
      return;
    }
    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM |
                         FOS_PATHMUSTEXIST);
    }
    dialog->SetTitle(L"Select Folder");

    hr = dialog->Show(owner_hwnd);
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      result->Success();
      return;
    }
    if (FAILED(hr)) {
      result->Error("PICKER_ERROR", "Could not open folder picker.");
      return;
    }

    ScopedComPtr<IShellItem> item;
    if (FAILED(dialog->GetResult(item.Put())) || !item) {
      result->Success();
      return;
    }
    PWSTR path_wide = nullptr;
    if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path_wide)) ||
        path_wide == nullptr) {
      result->Success();
      return;
    }
    const std::string path_utf8 = Utf8FromUtf16(path_wide);
    ::CoTaskMemFree(path_wide);
    if (path_utf8.empty()) {
      result->Success();
      return;
    }

    std::string label_utf8;
    PWSTR label_wide = nullptr;
    if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY, &label_wide)) &&
        label_wide != nullptr) {
      label_utf8 = Utf8FromUtf16(label_wide);
      ::CoTaskMemFree(label_wide);
    }
    if (label_utf8.empty()) {
      label_utf8 = path_utf8;
    }

    flutter::EncodableMap map;
    map[flutter::EncodableValue("uri")] = flutter::EncodableValue(path_utf8);
    map[flutter::EncodableValue("label")] = flutter::EncodableValue(label_utf8);
    result->Success(flutter::EncodableValue(map));
    return;
  }

  if (method == "pickMediaFile" || method == "pickMediaFiles") {
    const bool allow_multiple = (method == "pickMediaFiles");
    ScopedComPtr<IFileOpenDialog> dialog;
    HRESULT hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_ALL,
                                    IID_IFileOpenDialog,
                                    reinterpret_cast<void**>(dialog.Put()));
    if (FAILED(hr) || !dialog) {
      result->Error("PICKER_ERROR", "Could not initialize file picker.");
      return;
    }
    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      DWORD next_options = options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST;
      if (allow_multiple) {
        next_options |= FOS_ALLOWMULTISELECT;
      }
      dialog->SetOptions(next_options);
    }
    dialog->SetTitle(allow_multiple ? L"Select Media Files"
                                    : L"Select Media File");

    static const COMDLG_FILTERSPEC kMediaFilters[] = {
        {L"Media Files (*.png;*.jpg;*.jpeg;*.gif;*.webp;*.mp4;*.webm)",
         L"*.png;*.jpg;*.jpeg;*.gif;*.webp;*.mp4;*.webm"},
        {L"All Files (*.*)", L"*.*"},
    };
    dialog->SetFileTypes(static_cast<UINT>(std::size(kMediaFilters)),
                         kMediaFilters);
    dialog->SetFileTypeIndex(1);

    hr = dialog->Show(owner_hwnd);
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      if (allow_multiple) {
        result->Success(flutter::EncodableValue(flutter::EncodableList()));
      } else {
        result->Success();
      }
      return;
    }
    if (FAILED(hr)) {
      result->Error("PICKER_ERROR", "Could not open file picker.");
      return;
    }

    if (!allow_multiple) {
      ScopedComPtr<IShellItem> item;
      if (FAILED(dialog->GetResult(item.Put())) || !item) {
        result->Success();
        return;
      }
      auto mapped = BuildPickedMediaMap(item.Get());
      if (mapped.has_value()) {
        result->Success(flutter::EncodableValue(*mapped));
      } else {
        result->Success();
      }
      return;
    }

    ScopedComPtr<IShellItemArray> items;
    flutter::EncodableList out_list;
    if (SUCCEEDED(dialog->GetResults(items.Put())) && items) {
      DWORD count = 0;
      if (SUCCEEDED(items->GetCount(&count))) {
        for (DWORD i = 0; i < count; ++i) {
          ScopedComPtr<IShellItem> item;
          if (SUCCEEDED(items->GetItemAt(i, item.Put())) && item) {
            auto mapped = BuildPickedMediaMap(item.Get());
            if (mapped.has_value()) {
              out_list.push_back(flutter::EncodableValue(*mapped));
            }
          }
        }
      }
    }
    result->Success(flutter::EncodableValue(out_list));
    return;
  }

  result->NotImplemented();
}

// Computes "none" / "cellular" (metered) / "wifi" (unmetered). Uses
// |existing_nlm| when provided, otherwise creates a temporary manager. Every
// COM failure degrades gracefully.
std::string ComputeWindowsNetworkType(INetworkListManager* existing_nlm) {
  ScopedComPtr<INetworkListManager> owned_nlm;
  INetworkListManager* nlm = existing_nlm;
  if (nlm == nullptr) {
    const HRESULT create_hr = ::CoCreateInstance(
        CLSID_NetworkListManager, nullptr, CLSCTX_ALL,
        __uuidof(INetworkListManager),
        reinterpret_cast<void**>(owned_nlm.Put()));
    if (SUCCEEDED(create_hr) && owned_nlm) {
      nlm = owned_nlm.Get();
    }
  }

  bool connected = false;
  bool resolved = false;
  if (nlm != nullptr) {
    NLM_CONNECTIVITY connectivity = NLM_CONNECTIVITY_DISCONNECTED;
    if (SUCCEEDED(nlm->GetConnectivity(&connectivity))) {
      const DWORD connectivity_bits = static_cast<DWORD>(connectivity);
      if ((connectivity_bits & kInternetConnectivityMask) != 0u) {
        connected = true;
        resolved = true;
      } else if (connectivity_bits ==
                 static_cast<DWORD>(NLM_CONNECTIVITY_DISCONNECTED)) {
        resolved = true;
      }
    }
  }
  if (!resolved) {
    DWORD flags = 0;
    connected = ::InternetGetConnectedState(&flags, 0) != FALSE;
  }
  if (!connected) {
    return "none";
  }

  if (nlm != nullptr) {
    ScopedComPtr<INetworkCostManager> cost_manager;
    const HRESULT qi_hr = nlm->QueryInterface(
        __uuidof(INetworkCostManager),
        reinterpret_cast<void**>(cost_manager.Put()));
    if (SUCCEEDED(qi_hr) && cost_manager) {
      DWORD cost = 0;
      if (SUCCEEDED(cost_manager->GetCost(&cost, nullptr)) &&
          (cost & kMeteredCostMask) != 0u) {
        return "cellular";
      }
    }
  }
  return "wifi";
}

bool CopyTextToWindowsClipboard(HWND owner_hwnd, const std::string& utf8_text) {
  const std::wstring wide = Utf16FromUtf8(utf8_text);
  if (wide.empty() || wide.size() > (SIZE_MAX / sizeof(wchar_t)) - 1) {
    return false;
  }
  const size_t byte_count = (wide.size() + 1) * sizeof(wchar_t);
  HGLOBAL hmem = ::GlobalAlloc(GMEM_MOVEABLE, byte_count);
  if (hmem == nullptr) {
    return false;
  }
  void* locked = ::GlobalLock(hmem);
  if (locked == nullptr) {
    ::GlobalFree(hmem);
    return false;
  }
  std::memcpy(locked, wide.c_str(), byte_count);
  ::GlobalUnlock(hmem);

  if (!::OpenClipboard(owner_hwnd)) {
    ::GlobalFree(hmem);
    return false;
  }
  if (!::EmptyClipboard()) {
    ::CloseClipboard();
    ::GlobalFree(hmem);
    return false;
  }
  if (::SetClipboardData(CF_UNICODETEXT, hmem) == nullptr) {
    ::CloseClipboard();
    ::GlobalFree(hmem);
    return false;
  }
  ::CloseClipboard();
  return true;
}

bool HasWideSuffixCi(const std::wstring& str, const wchar_t* suffix) {
  const size_t suffix_len = std::wcslen(suffix);
  if (str.size() < suffix_len) return false;
  const size_t offset = str.size() - suffix_len;
  for (size_t i = 0; i < suffix_len; ++i) {
    if (::towlower(str[offset + i]) != ::towlower(suffix[i])) {
      return false;
    }
  }
  return true;
}

bool IsBlockedWindowsSensitivePath(const std::wstring& path) {
  static constexpr const wchar_t* kBlockedExtensions[] = {
      L".sqlite",     L".sqlite-wal", L".sqlite-shm", L".sqlite-journal",
      L".db",         L".db-wal",     L".db-shm",     L".db-journal",
      L".xml",        L".plist",      L".pem",        L".key",
      L".p12",        L".pfx",
  };
  const size_t sep = path.find_last_of(L"\\/");
  const std::wstring leaf =
      (sep == std::wstring::npos) ? path : path.substr(sep + 1);
  for (const wchar_t* ext : kBlockedExtensions) {
    if (HasWideSuffixCi(leaf, ext)) {
      return true;
    }
  }

  static constexpr const wchar_t* kBlockedDirSegments[] = {
      L"shared_prefs", L"databases", L".ssh", L".gnupg", L".aws", L".kube",
  };
  const size_t dir_end = (sep == std::wstring::npos) ? 0 : sep;
  size_t pos = 0;
  while (pos < dir_end) {
    while (pos < dir_end && (path[pos] == L'\\' || path[pos] == L'/')) ++pos;
    size_t next = path.find_first_of(L"\\/", pos);
    if (next == std::wstring::npos || next > dir_end) next = dir_end;
    if (next > pos) {
      std::wstring seg = path.substr(pos, next - pos);
      std::transform(seg.begin(), seg.end(), seg.begin(),
                     [](wchar_t c) { return static_cast<wchar_t>(::towlower(c)); });
      for (const wchar_t* blocked : kBlockedDirSegments) {
        if (seg == blocked) {
          return true;
        }
      }
    }
    pos = next;
  }
  return false;
}

bool CopyFileToWindowsClipboard(HWND owner_hwnd, const std::string& utf8_path) {
  if (utf8_path.empty() || utf8_path.find('\0') != std::string::npos) {
    return false;
  }
  const std::wstring wide_path = Utf16FromUtf8(utf8_path);
  if (wide_path.empty()) {
    return false;
  }
  // Reject device/UNC paths (e.g., \\.\, \\?\, \\server\share).
  if (wide_path.size() >= 2 &&
      (wide_path[0] == L'\\' || wide_path[0] == L'/') &&
      (wide_path[1] == L'\\' || wide_path[1] == L'/')) {
    return false;
  }
  const DWORD attrs = ::GetFileAttributesW(wide_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES ||
      (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0 ||
      (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
    return false;
  }

  // Open without following a reparse point on the target and resolve the final
  // canonical path so ancestor symlinks/junctions are checked too.
  HANDLE file_handle = ::CreateFileW(
      wide_path.c_str(), FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file_handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  BY_HANDLE_FILE_INFORMATION info = {};
  const bool got_info = ::GetFileInformationByHandle(file_handle, &info) != FALSE;
  if (!got_info ||
      (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0 ||
      (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
    ::CloseHandle(file_handle);
    return false;
  }

  std::wstring full_path;
  const DWORD final_len = ::GetFinalPathNameByHandleW(
      file_handle, nullptr, 0, FILE_NAME_NORMALIZED);
  if (final_len > 0) {
    std::wstring resolved(static_cast<size_t>(final_len), L'\0');
    const DWORD written = ::GetFinalPathNameByHandleW(
        file_handle, resolved.data(), final_len, FILE_NAME_NORMALIZED);
    if (written > 0 && written < final_len) {
      resolved.resize(static_cast<size_t>(written));
      if (resolved.rfind(L"\\\\?\\UNC\\", 0) == 0) {
        ::CloseHandle(file_handle);
        return false;
      }
      if (resolved.rfind(L"\\\\?\\", 0) == 0) {
        resolved.erase(0, 4);
      }
      full_path = std::move(resolved);
    }
  }
  ::CloseHandle(file_handle);

  if (full_path.empty()) {
    const DWORD required_len =
        ::GetFullPathNameW(wide_path.c_str(), 0, nullptr, nullptr);
    if (required_len == 0) {
      return false;
    }
    std::wstring resolved(static_cast<size_t>(required_len), L'\0');
    const DWORD written = ::GetFullPathNameW(
        wide_path.c_str(), required_len, resolved.data(), nullptr);
    if (written == 0 || written >= required_len) {
      return false;
    }
    resolved.resize(static_cast<size_t>(written));
    full_path = std::move(resolved);
  }
  std::replace(full_path.begin(), full_path.end(), L'/', L'\\');

  if (IsBlockedWindowsSensitivePath(full_path)) {
    return false;
  }

  if (full_path.empty() ||
      full_path.size() >
          ((SIZE_MAX - sizeof(DROPFILES)) / sizeof(wchar_t)) - 2) {
    return false;
  }

  const size_t total_bytes =
      sizeof(DROPFILES) + (full_path.size() + 2) * sizeof(wchar_t);
  HGLOBAL hmem = ::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, total_bytes);
  if (hmem == nullptr) {
    return false;
  }
  void* locked = ::GlobalLock(hmem);
  if (locked == nullptr) {
    ::GlobalFree(hmem);
    return false;
  }

  auto* drop_files = static_cast<DROPFILES*>(locked);
  drop_files->pFiles = static_cast<DWORD>(sizeof(DROPFILES));
  drop_files->pt.x = 0;
  drop_files->pt.y = 0;
  drop_files->fNC = FALSE;
  drop_files->fWide = TRUE;
  auto* path_dest = reinterpret_cast<wchar_t*>(
      static_cast<uint8_t*>(locked) + sizeof(DROPFILES));
  std::memcpy(path_dest, full_path.data(), full_path.size() * sizeof(wchar_t));
  path_dest[full_path.size()] = L'\0';
  path_dest[full_path.size() + 1] = L'\0';
  ::GlobalUnlock(hmem);

  if (!::OpenClipboard(owner_hwnd)) {
    ::GlobalFree(hmem);
    return false;
  }
  if (!::EmptyClipboard()) {
    ::CloseClipboard();
    ::GlobalFree(hmem);
    return false;
  }
  if (::SetClipboardData(CF_HDROP, hmem) == nullptr) {
    ::CloseClipboard();
    ::GlobalFree(hmem);
    return false;
  }
  ::CloseClipboard();
  return true;
}

void HandleShareCall(
    HWND owner_hwnd,
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const flutter::EncodableValue* args = call.arguments();

  if (method == "shareText") {
    const std::string* text = LookupStringArg(args, "text");
    const bool handled = (text != nullptr && !text->empty()) &&
                         CopyTextToWindowsClipboard(owner_hwnd, *text);
    if (handled) {
      result->Success(flutter::EncodableValue(std::string("copied")));
    } else {
      result->Success(flutter::EncodableValue(false));
    }
    return;
  }

  if (method == "shareFile") {
    const std::string* file_path = LookupStringArg(args, "filePath");
    if (file_path == nullptr) {
      file_path = LookupStringArg(args, "path");
    }
    const bool handled = (file_path != nullptr && !file_path->empty()) &&
                         CopyFileToWindowsClipboard(owner_hwnd, *file_path);
    if (handled) {
      result->Success(flutter::EncodableValue(std::string("copied")));
    } else {
      result->Success(flutter::EncodableValue(false));
    }
    return;
  }

  result->NotImplemented();
}

}  // namespace

// Receives INetworkListManagerEvents / INetworkCostManagerEvents callbacks and
// forwards them to the window thread as kNetworkChangedMessage. The window
// recomputes the network type when the message is handled.
class NetworkEventSink final : public INetworkListManagerEvents,
                               public INetworkCostManagerEvents {
 public:
  explicit NetworkEventSink(HWND target) : ref_count_(1), target_(target) {}

  NetworkEventSink(const NetworkEventSink&) = delete;
  NetworkEventSink& operator=(const NetworkEventSink&) = delete;

  // Stops forwarding events; safe to call multiple times.
  void Detach() { target_.store(nullptr); }

  // IUnknown:
  IFACEMETHODIMP QueryInterface(REFIID riid, void** object) override {
    if (object == nullptr) {
      return E_POINTER;
    }
    *object = nullptr;
    if (IsEqualIID(riid, __uuidof(IUnknown)) ||
        IsEqualIID(riid, __uuidof(INetworkListManagerEvents))) {
      *object = static_cast<INetworkListManagerEvents*>(this);
    } else if (IsEqualIID(riid, __uuidof(INetworkCostManagerEvents))) {
      *object = static_cast<INetworkCostManagerEvents*>(this);
    } else {
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }

  IFACEMETHODIMP_(ULONG) AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&ref_count_));
  }

  IFACEMETHODIMP_(ULONG) Release() override {
    const LONG remaining = ::InterlockedDecrement(&ref_count_);
    if (remaining == 0) {
      delete this;
    }
    return static_cast<ULONG>(remaining);
  }

  // INetworkListManagerEvents:
  IFACEMETHODIMP ConnectivityChanged(NLM_CONNECTIVITY) override {
    PostChanged();
    return S_OK;
  }

  // INetworkCostManagerEvents:
  IFACEMETHODIMP CostChanged(DWORD, NLM_SOCKADDR*) override {
    PostChanged();
    return S_OK;
  }

  IFACEMETHODIMP DataPlanStatusChanged(NLM_SOCKADDR*) override {
    PostChanged();
    return S_OK;
  }

 private:
  ~NetworkEventSink() = default;

  void PostChanged() {
    const HWND target = target_.load();
    if (target != nullptr) {
      ::PostMessageW(target, kNetworkChangedMessage, 0, 0);
    }
  }

  LONG ref_count_;
  std::atomic<HWND> target_;
};

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  // Normally already done in OnDestroy; both calls are idempotent. Covers the
  // path where the base destructor's Destroy() cannot dispatch to our override.
  StopNetworkMonitoring();
  RemoveTrayIcon();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterPlatformChannels();
  StartNetworkMonitoring();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::RegisterPlatformChannels() {
  flutter::BinaryMessenger* messenger = flutter_controller_->engine()->messenger();
  const auto* codec = &flutter::StandardMethodCodec::GetInstance();

  secure_storage_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kSecureStorageChannelName, codec);
  secure_storage_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        HandleSecureStorageCall(call, std::move(result));
      });

  storage_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kStorageChannelName, codec);
  storage_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleStorageCall(GetHandle(), call, std::move(result));
      });

  network_status_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kNetworkStatusChannelName, codec);
  network_status_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& network_method = call.method_name();
        if (network_method == "getNetworkType" ||
            network_method == "getNetworkStatus") {
          result->Success(flutter::EncodableValue(
              ComputeWindowsNetworkType(network_list_manager_)));
          return;
        }
        result->NotImplemented();
      });

  share_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kShareChannelName, codec);
  share_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleShareCall(GetHandle(), call, std::move(result));
      });

  notifications_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kNotificationsChannelName, codec);
  notifications_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& notify_method = call.method_name();
        if (notify_method == "requestPermission") {
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (notify_method == "show") {
          const flutter::EncodableValue* notify_args = call.arguments();
          const std::string* title = LookupStringArg(notify_args, "title");
          const std::string* body = LookupStringArg(notify_args, "body");
          const std::wstring title_wide =
              (title != nullptr) ? Utf16FromUtf8(*title) : std::wstring();
          const std::wstring body_wide =
              (body != nullptr) ? Utf16FromUtf8(*body) : std::wstring();
          const bool shown = ShowTrayNotification(title_wide, body_wide);
          result->Success(flutter::EncodableValue(shown));
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::StartNetworkMonitoring() {
  const HWND hwnd = GetHandle();
  if (hwnd == nullptr || network_list_manager_ != nullptr) {
    return;
  }

  const HRESULT create_hr = ::CoCreateInstance(
      CLSID_NetworkListManager, nullptr, CLSCTX_ALL,
      IID_PPV_ARGS(&network_list_manager_));
  if (FAILED(create_hr) || network_list_manager_ == nullptr) {
    network_list_manager_ = nullptr;
    return;
  }

  network_sink_ = new (std::nothrow) NetworkEventSink(hwnd);
  if (network_sink_ != nullptr) {
    IConnectionPointContainer* container = nullptr;
    const HRESULT container_hr =
        network_list_manager_->QueryInterface(IID_PPV_ARGS(&container));
    if (SUCCEEDED(container_hr) && container != nullptr) {
      IUnknown* sink_unknown =
          static_cast<INetworkListManagerEvents*>(network_sink_);

      if (SUCCEEDED(container->FindConnectionPoint(
              __uuidof(INetworkListManagerEvents),
              &connectivity_connection_point_)) &&
          connectivity_connection_point_ != nullptr) {
        DWORD connectivity_cookie = 0;
        if (SUCCEEDED(connectivity_connection_point_->Advise(
                sink_unknown, &connectivity_cookie))) {
          connectivity_cookie_ = connectivity_cookie;
        }
      } else {
        connectivity_connection_point_ = nullptr;
      }

      if (SUCCEEDED(container->FindConnectionPoint(
              __uuidof(INetworkCostManagerEvents), &cost_connection_point_)) &&
          cost_connection_point_ != nullptr) {
        DWORD cost_cookie = 0;
        if (SUCCEEDED(
                cost_connection_point_->Advise(sink_unknown, &cost_cookie))) {
          cost_cookie_ = cost_cookie;
        }
      } else {
        cost_connection_point_ = nullptr;
      }

      container->Release();
    }
  }

  last_network_type_ = ComputeWindowsNetworkType(network_list_manager_);
}

void FlutterWindow::StopNetworkMonitoring() {
  if (network_sink_ != nullptr) {
    network_sink_->Detach();
  }
  if (connectivity_connection_point_ != nullptr) {
    if (connectivity_cookie_ != 0) {
      connectivity_connection_point_->Unadvise(connectivity_cookie_);
    }
    connectivity_connection_point_->Release();
    connectivity_connection_point_ = nullptr;
  }
  connectivity_cookie_ = 0;
  if (cost_connection_point_ != nullptr) {
    if (cost_cookie_ != 0) {
      cost_connection_point_->Unadvise(cost_cookie_);
    }
    cost_connection_point_->Release();
    cost_connection_point_ = nullptr;
  }
  cost_cookie_ = 0;
  if (network_list_manager_ != nullptr) {
    network_list_manager_->Release();
    network_list_manager_ = nullptr;
  }
  if (network_sink_ != nullptr) {
    network_sink_->Release();
    network_sink_ = nullptr;
  }
}

void FlutterWindow::HandleNetworkChanged() {
  if (!network_status_channel_) {
    return;
  }
  const std::string type = ComputeWindowsNetworkType(network_list_manager_);
  if (type == last_network_type_) {
    return;
  }
  last_network_type_ = type;
  network_status_channel_->InvokeMethod(
      "networkChanged", std::make_unique<flutter::EncodableValue>(type));
}

bool FlutterWindow::EnsureTrayIcon() {
  if (tray_icon_added_) {
    return true;
  }
  const HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return false;
  }

  NOTIFYICONDATAW nid = {};
  nid.cbSize = static_cast<DWORD>(sizeof(NOTIFYICONDATAW));
  nid.hWnd = hwnd;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
  nid.uCallbackMessage = kTrayCallbackMessage;
  // LR_SHARED: the system owns the icon, so it must never be destroyed here.
  nid.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON),
      LR_DEFAULTCOLOR | LR_SHARED));
  if (nid.hIcon == nullptr) {
    nid.hIcon = ::LoadIconW(nullptr, IDI_APPLICATION);
  }
  wcsncpy_s(nid.szTip, ARRAYSIZE(nid.szTip), L"e305", _TRUNCATE);

  if (!::Shell_NotifyIconW(NIM_ADD, &nid)) {
    return false;
  }
  nid.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &nid);

  tray_hwnd_ = hwnd;
  tray_icon_added_ = true;
  return true;
}

bool FlutterWindow::ShowTrayNotification(const std::wstring& title,
                                         const std::wstring& body) {
  // An empty szInfo removes the balloon instead of showing one.
  const std::wstring& info = body.empty() ? title : body;
  if (info.empty()) {
    return false;
  }
  if (!EnsureTrayIcon()) {
    return false;
  }

  NOTIFYICONDATAW nid = {};
  nid.cbSize = static_cast<DWORD>(sizeof(NOTIFYICONDATAW));
  nid.hWnd = tray_hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_INFO;
  nid.dwInfoFlags = NIIF_INFO;
  wcsncpy_s(nid.szInfoTitle, ARRAYSIZE(nid.szInfoTitle), title.c_str(),
            _TRUNCATE);
  wcsncpy_s(nid.szInfo, ARRAYSIZE(nid.szInfo), info.c_str(), _TRUNCATE);
  return ::Shell_NotifyIconW(NIM_MODIFY, &nid) != FALSE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_icon_added_) {
    return;
  }
  NOTIFYICONDATAW nid = {};
  nid.cbSize = static_cast<DWORD>(sizeof(NOTIFYICONDATAW));
  nid.hWnd = tray_hwnd_;
  nid.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &nid);
  tray_icon_added_ = false;
  tray_hwnd_ = nullptr;
}

void FlutterWindow::RestoreAndFocusWindow(HWND hwnd) {
  if (hwnd == nullptr) {
    return;
  }
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::OnDestroy() {
  // Stop COM event delivery and remove the tray icon before tearing down the
  // channels they report through. Both are idempotent.
  StopNetworkMonitoring();
  RemoveTrayIcon();

  secure_storage_channel_.reset();
  storage_channel_.reset();
  network_status_channel_.reset();
  share_channel_.reset();
  notifications_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
    case kNetworkChangedMessage:
      HandleNetworkChanged();
      return 0;
    case kTrayCallbackMessage: {
      // NOTIFYICON_VERSION_4: the event is in LOWORD(lparam).
      const UINT tray_event = static_cast<UINT>(LOWORD(lparam));
      switch (tray_event) {
        case NIN_BALLOONUSERCLICK:
        case NIN_SELECT:
        case NIN_KEYSELECT:
        case WM_LBUTTONUP:
          RestoreAndFocusWindow(hwnd);
          break;
        default:
          break;
      }
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
