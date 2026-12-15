#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayCallbackMsg = WM_APP + 1;
constexpr UINT kTrayIconId = 1001;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             WindowsTrayMode tray_mode)
    : project_(project), tray_mode_(tray_mode) {}

FlutterWindow::~FlutterWindow() {
  RemoveTrayIcon();
}

void FlutterWindow::AddTrayIcon(HWND hwnd) {
  if (tray_mode_ == WindowsTrayMode::kWindowOnly || tray_added_) {
    return;
  }
  tray_icon_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_icon_.hWnd = hwnd;
  tray_icon_.uID = kTrayIconId;
  tray_icon_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_icon_.uCallbackMessage = kTrayCallbackMsg;
  tray_icon_.hIcon =
      ::LoadIconW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcsncpy_s(tray_icon_.szTip, L"Files - Gokapi (Flutter)", _TRUNCATE);
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &tray_icon_) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_icon_);
    tray_added_ = false;
  }
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  AddTrayIcon(GetHandle());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_CLOSE:
      if (tray_mode_ == WindowsTrayMode::kHide ||
          tray_mode_ == WindowsTrayMode::kHideTrim) {
        ::ShowWindow(hwnd, SW_HIDE);
        if (tray_mode_ == WindowsTrayMode::kHideTrim) {
          ::SetProcessWorkingSetSize(::GetCurrentProcess(),
                                     static_cast<SIZE_T>(-1),
                                     static_cast<SIZE_T>(-1));
        }
        return 0;
      }
      break;
    case kTrayCallbackMsg:
      if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
        if (::IsWindowVisible(hwnd)) {
          ::ShowWindow(hwnd, SW_HIDE);
        } else {
          ::ShowWindow(hwnd, SW_SHOW);
          ::SetForegroundWindow(hwnd);
        }
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
