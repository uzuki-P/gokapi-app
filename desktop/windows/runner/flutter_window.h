#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shellapi.h>

#include <memory>

#include "win32_window.h"

enum class WindowsTrayMode {
  kWindowOnly = 0,
  kHide = 1,
  kHideTrim = 2,
};

// A window that hosts a Flutter view with close-to-tray, drag-in, and drag-out support.
class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project,
                         WindowsTrayMode tray_mode = WindowsTrayMode::kHideTrim);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void AddTrayIcon(HWND hwnd);
  void RemoveTrayIcon();
  void HideToTray(HWND hwnd);
  void RestoreFromTray(HWND hwnd);
  void SetupDesktopChannel();

  flutter::DartProject project_;
  WindowsTrayMode tray_mode_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      desktop_channel_;
  NOTIFYICONDATAW tray_icon_{};
  bool tray_added_ = false;
  int trim_stage_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
