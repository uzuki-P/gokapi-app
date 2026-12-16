#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <ole2.h>
#include <shlobj.h>

#include <atomic>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayCallbackMsg = WM_APP + 1;
constexpr UINT kTrayIconId = 1001;
constexpr UINT kTrayMenuShow = 2001;
constexpr UINT kTrayMenuQuit = 2002;
constexpr UINT_PTR kTrimTimerId = 3001;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return L"";
  std::wstring out(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        out.data(), len);
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return "";
  int len = ::WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                  static_cast<int>(wide.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (len <= 0) return "";
  std::string out(static_cast<size_t>(len), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                        out.data(), len, nullptr, nullptr);
  return out;
}

class SimpleDropSource final : public IDropSource {
 public:
  SimpleDropSource() : ref_count_(1) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppv) override {
    if (riid == IID_IUnknown || riid == IID_IDropSource) {
      *ppv = static_cast<IDropSource*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }

  ULONG STDMETHODCALLTYPE Release() override {
    ULONG count = --ref_count_;
    if (count == 0) delete this;
    return count;
  }

  HRESULT STDMETHODCALLTYPE QueryContinueDrag(BOOL escape_pressed,
                                              DWORD key_state) override {
    if (escape_pressed) return DRAGDROP_S_CANCEL;
    if ((key_state & MK_LBUTTON) == 0) return DRAGDROP_S_DROP;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE GiveFeedback(DWORD) override {
    return DRAGDROP_S_USEDEFAULTCURSORS;
  }

 private:
  std::atomic<ULONG> ref_count_;
};

class SimpleDataObject final : public IDataObject {
 public:
  SimpleDataObject(std::vector<std::wstring> paths, std::wstring text)
      : ref_count_(1), paths_(std::move(paths)), text_(std::move(text)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppv) override {
    if (riid == IID_IUnknown || riid == IID_IDataObject) {
      *ppv = static_cast<IDataObject*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }

  ULONG STDMETHODCALLTYPE Release() override {
    ULONG count = --ref_count_;
    if (count == 0) delete this;
    return count;
  }

  HRESULT STDMETHODCALLTYPE GetData(FORMATETC* fmt, STGMEDIUM* med) override {
    if (!fmt || !med) return E_INVALIDARG;
    if (fmt->dwAspect != DVASPECT_CONTENT || (fmt->tymed & TYMED_HGLOBAL) == 0) {
      return DV_E_FORMATETC;
    }

    if (fmt->cfFormat == CF_HDROP && !paths_.empty()) {
      size_t chars = 1;  // final double-null terminator
      for (const auto& p : paths_) {
        chars += p.size() + 1;
      }
      size_t bytes = sizeof(DROPFILES) + chars * sizeof(wchar_t);
      HGLOBAL hmem = ::GlobalAlloc(GHND, bytes);
      if (!hmem) return E_OUTOFMEMORY;
      auto* df = static_cast<DROPFILES*>(::GlobalLock(hmem));
      df->pFiles = sizeof(DROPFILES);
      df->fWide = TRUE;
      wchar_t* dst =
          reinterpret_cast<wchar_t*>(reinterpret_cast<BYTE*>(df) + sizeof(DROPFILES));
      for (const auto& p : paths_) {
        std::memcpy(dst, p.c_str(), (p.size() + 1) * sizeof(wchar_t));
        dst += p.size() + 1;
      }
      *dst = L'\0';
      ::GlobalUnlock(hmem);
      med->tymed = TYMED_HGLOBAL;
      med->hGlobal = hmem;
      med->pUnkForRelease = nullptr;
      return S_OK;
    }

    if (fmt->cfFormat == CF_UNICODETEXT && !text_.empty()) {
      size_t bytes = (text_.size() + 1) * sizeof(wchar_t);
      HGLOBAL hmem = ::GlobalAlloc(GHND, bytes);
      if (!hmem) return E_OUTOFMEMORY;
      auto* dst = static_cast<wchar_t*>(::GlobalLock(hmem));
      std::memcpy(dst, text_.c_str(), bytes);
      ::GlobalUnlock(hmem);
      med->tymed = TYMED_HGLOBAL;
      med->hGlobal = hmem;
      med->pUnkForRelease = nullptr;
      return S_OK;
    }

    return DV_E_FORMATETC;
  }

  HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC*, STGMEDIUM*) override {
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC* fmt) override {
    if (!fmt || fmt->dwAspect != DVASPECT_CONTENT ||
        (fmt->tymed & TYMED_HGLOBAL) == 0) {
      return DV_E_FORMATETC;
    }
    if (fmt->cfFormat == CF_HDROP && !paths_.empty()) return S_OK;
    if (fmt->cfFormat == CF_UNICODETEXT && !text_.empty()) return S_OK;
    return DV_E_FORMATETC;
  }

  HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC*,
                                                  FORMATETC* out) override {
    if (out) out->ptd = nullptr;
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE SetData(FORMATETC*, STGMEDIUM*, BOOL) override {
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD direction,
                                          IEnumFORMATETC** out) override {
    if (direction != DATADIR_GET || !out) return E_NOTIMPL;
    std::vector<FORMATETC> fmts;
    if (!paths_.empty()) {
      fmts.push_back(
          {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL});
    }
    if (!text_.empty()) {
      fmts.push_back(
          {CF_UNICODETEXT, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL});
    }
    if (fmts.empty()) return E_FAIL;
    return ::SHCreateStdEnumFmtEtc(static_cast<UINT>(fmts.size()), fmts.data(),
                                   out);
  }

  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC*, DWORD, IAdviseSink*,
                                    DWORD*) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA**) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

 private:
  std::atomic<ULONG> ref_count_;
  std::vector<std::wstring> paths_;
  std::wstring text_;
};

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
  wcsncpy_s(tray_icon_.szTip, L"Files - Gokapi", _TRUNCATE);
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &tray_icon_) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_icon_);
    tray_added_ = false;
  }
}

void FlutterWindow::HideToTray(HWND hwnd) {
  ::ShowWindow(hwnd, SW_HIDE);
  if (tray_mode_ == WindowsTrayMode::kHideTrim) {
    ::SetProcessWorkingSetSize(::GetCurrentProcess(), static_cast<SIZE_T>(-1),
                               static_cast<SIZE_T>(-1));
    trim_stage_ = 1;
    ::SetTimer(hwnd, kTrimTimerId, 600, nullptr);
  }
}

void FlutterWindow::RestoreFromTray(HWND hwnd) {
  ::KillTimer(hwnd, kTrimTimerId);
  trim_stage_ = 0;
  ::ShowWindow(hwnd, SW_SHOW);
  ::ShowWindow(hwnd, SW_RESTORE);
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::SetupDesktopChannel() {
  desktop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "gokapi/desktop",
          &flutter::StandardMethodCodec::GetInstance());

  desktop_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "showWindow") {
          RestoreFromTray(GetHandle());
          result->Success();
          return;
        }
        if (call.method_name() == "setDarkTitleBar") {
          bool dark = false;
          if (const auto* b = std::get_if<bool>(call.arguments())) {
            dark = *b;
          }
          BOOL value = dark ? TRUE : FALSE;
          // DWMWA_USE_IMMERSIVE_DARK_MODE = 20 (Windows 10 2004+ / Windows 11)
          ::DwmSetWindowAttribute(GetHandle(), 20, &value, sizeof(value));
          result->Success();
          return;
        }
        if (call.method_name() == "startDragOut") {
          std::vector<std::wstring> paths;
          std::wstring text;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto pit = map->find(flutter::EncodableValue("paths"));
            if (pit != map->end()) {
              if (const auto* list =
                      std::get_if<flutter::EncodableList>(&pit->second)) {
                for (const auto& item : *list) {
                  if (const auto* s = std::get_if<std::string>(&item)) {
                    auto w = Utf8ToWide(*s);
                    if (!w.empty()) paths.push_back(std::move(w));
                  }
                }
              }
            }
            auto tit = map->find(flutter::EncodableValue("text"));
            if (tit != map->end()) {
              if (const auto* s = std::get_if<std::string>(&tit->second)) {
                text = Utf8ToWide(*s);
              }
            }
          }
          if (!paths.empty() || !text.empty()) {
            auto* data_obj =
                new SimpleDataObject(std::move(paths), std::move(text));
            auto* drop_src = new SimpleDropSource();
            DWORD effect = DROPEFFECT_NONE;
            ::DoDragDrop(data_obj, drop_src, DROPEFFECT_COPY, &effect);
            drop_src->Release();
            data_obj->Release();
          }
          result->Success();
          return;
        }
        result->NotImplemented();
      });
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

  SetupDesktopChannel();
  AddTrayIcon(GetHandle());
  ::DragAcceptFiles(GetHandle(), TRUE);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  ::KillTimer(GetHandle(), kTrimTimerId);
  RemoveTrayIcon();
  desktop_channel_.reset();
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
    case WM_DROPFILES: {
      HDROP hdrop = reinterpret_cast<HDROP>(wparam);
      UINT count = ::DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
      flutter::EncodableList dropped;
      for (UINT i = 0; i < count; ++i) {
        UINT len = ::DragQueryFileW(hdrop, i, nullptr, 0);
        if (len > 0) {
          std::wstring buf(len + 1, L'\0');
          ::DragQueryFileW(hdrop, i, buf.data(), len + 1);
          buf.resize(len);
          dropped.emplace_back(WideToUtf8(buf));
        }
      }
      ::DragFinish(hdrop);
      if (!dropped.empty() && desktop_channel_) {
        desktop_channel_->InvokeMethod(
            "onFilesDropped",
            std::make_unique<flutter::EncodableValue>(std::move(dropped)));
      }
      return 0;
    }
    case WM_TIMER:
      if (wparam == kTrimTimerId) {
        if (!::IsWindowVisible(hwnd) &&
            tray_mode_ == WindowsTrayMode::kHideTrim) {
          ::SetProcessWorkingSetSize(::GetCurrentProcess(),
                                     static_cast<SIZE_T>(-1),
                                     static_cast<SIZE_T>(-1));
          if (trim_stage_ == 1) {
            trim_stage_ = 2;
            ::SetTimer(hwnd, kTrimTimerId, 2000, nullptr);
            return 0;
          }
        }
        ::KillTimer(hwnd, kTrimTimerId);
        trim_stage_ = 0;
        return 0;
      }
      break;
    case WM_CLOSE:
      if (tray_mode_ == WindowsTrayMode::kHide ||
          tray_mode_ == WindowsTrayMode::kHideTrim) {
        HideToTray(hwnd);
        return 0;
      }
      break;
    case kTrayCallbackMsg:
      if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
        if (::IsWindowVisible(hwnd)) {
          HideToTray(hwnd);
        } else {
          RestoreFromTray(hwnd);
        }
        return 0;
      } else if (lparam == WM_RBUTTONUP) {
        HMENU menu = ::CreatePopupMenu();
        if (menu) {
          ::AppendMenuW(menu, MF_STRING, kTrayMenuShow,
                        ::IsWindowVisible(hwnd) ? L"Hide Gokapi"
                                                : L"Show Gokapi");
          ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
          ::AppendMenuW(menu, MF_STRING, kTrayMenuQuit, L"Quit");
          POINT pt{};
          ::GetCursorPos(&pt);
          ::SetForegroundWindow(hwnd);
          UINT cmd = ::TrackPopupMenu(
              menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, pt.x, pt.y,
              0, hwnd, nullptr);
          ::DestroyMenu(menu);
          if (cmd == kTrayMenuShow) {
            if (::IsWindowVisible(hwnd)) {
              HideToTray(hwnd);
            } else {
              RestoreFromTray(hwnd);
            }
          } else if (cmd == kTrayMenuQuit) {
            RemoveTrayIcon();
            ::DestroyWindow(hwnd);
            ::PostQuitMessage(0);
          }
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
