#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "win32_window.h"

#include <netlistmgr.h>
#include <ocidl.h>

// COM sink that forwards Network List Manager events to the window as a
// posted message. Defined in flutter_window.cpp.
class NetworkEventSink;

// A window that hosts a Flutter view and native Windows platform channels.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void RegisterPlatformChannels();

  // Network List Manager event subscription (live network_status pushes).
  void StartNetworkMonitoring();
  void StopNetworkMonitoring();
  void HandleNetworkChanged();

  // Tray icon + balloon notifications.
  bool EnsureTrayIcon();
  bool ShowTrayNotification(const std::wstring& title,
                            const std::wstring& body);
  void RemoveTrayIcon();
  void RestoreAndFocusWindow(HWND hwnd);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Platform channels registered on the Flutter binary messenger.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      secure_storage_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      storage_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      network_status_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      share_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      notifications_channel_;

  // Network monitoring state (all owned references, released in OnDestroy).
  INetworkListManager* network_list_manager_ = nullptr;
  IConnectionPoint* connectivity_connection_point_ = nullptr;
  IConnectionPoint* cost_connection_point_ = nullptr;
  DWORD connectivity_cookie_ = 0;
  DWORD cost_cookie_ = 0;
  NetworkEventSink* network_sink_ = nullptr;
  std::string last_network_type_;

  // Tray icon state.
  HWND tray_hwnd_ = nullptr;
  bool tray_icon_added_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
