#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <ole2.h>
#include <shellapi.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "resource.h"
#include "utils.h"

namespace {

int RunChildHostMode(HINSTANCE instance) {
  wchar_t exe_path[MAX_PATH] = {};
  ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);

  std::wstring cmd = std::wstring(L"\"") + exe_path + L"\" --window";
  std::vector<wchar_t> cmd_buf(cmd.begin(), cmd.end());
  cmd_buf.push_back(L'\0');

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  HANDLE child_handle = nullptr;
  if (::CreateProcessW(exe_path, cmd_buf.data(), nullptr, nullptr, FALSE, 0,
                       nullptr, nullptr, &si, &pi)) {
    ::CloseHandle(pi.hThread);
    child_handle = pi.hProcess;
  }

  WNDCLASSW wc{};
  wc.lpfnWndProc = ::DefWindowProcW;
  wc.hInstance = instance;
  wc.lpszClassName = L"GokapiFlutterTrayHost";
  ::RegisterClassW(&wc);

  HWND host_hwnd = ::CreateWindowExW(
      0, wc.lpszClassName, L"Gokapi Tray Host", 0, 0, 0, 0, 0, HWND_MESSAGE,
      nullptr, instance, nullptr);

  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = host_hwnd;
  nid.uID = 1002;
  nid.uFlags = NIF_ICON | NIF_TIP;
  nid.hIcon = ::LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
  wcsncpy_s(nid.szTip, L"Files - Gokapi (Flutter)", _TRUNCATE);
  ::Shell_NotifyIconW(NIM_ADD, &nid);

  bool trimmed_after_exit = false;
  ::MSG msg;
  while (true) {
    DWORD wait_res = child_handle != nullptr
                         ? ::MsgWaitForMultipleObjects(1, &child_handle, FALSE,
                                                       INFINITE, QS_ALLINPUT)
                         : ::MsgWaitForMultipleObjects(0, nullptr, FALSE,
                                                       INFINITE, QS_ALLINPUT);
    if (child_handle != nullptr && wait_res == WAIT_OBJECT_0) {
      ::CloseHandle(child_handle);
      child_handle = nullptr;
      if (!trimmed_after_exit) {
        ::SetProcessWorkingSetSize(::GetCurrentProcess(),
                                   static_cast<SIZE_T>(-1),
                                   static_cast<SIZE_T>(-1));
        trimmed_after_exit = true;
      }
    }
    while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      if (msg.message == WM_QUIT) {
        ::Shell_NotifyIconW(NIM_DELETE, &nid);
        if (child_handle != nullptr) {
          ::TerminateProcess(child_handle, 0);
          ::CloseHandle(child_handle);
        }
        return EXIT_SUCCESS;
      }
      ::TranslateMessage(&msg);
      ::DispatchMessageW(&msg);
    }
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> args = GetCommandLineArguments();
  WindowsTrayMode tray_mode = WindowsTrayMode::kHideTrim;
  for (const auto& a : args) {
    if (a == "--tray-mode=child") {
      return RunChildHostMode(instance);
    } else if (a == "--tray-mode=hide") {
      tray_mode = WindowsTrayMode::kHide;
    } else if (a == "--tray-mode=hide-trim") {
      tray_mode = WindowsTrayMode::kHideTrim;
    } else if (a == "--window") {
      tray_mode = WindowsTrayMode::kWindowOnly;
    }
  }

  ::OleInitialize(nullptr);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(args));

  FlutterWindow window(project, tray_mode);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1100, 720);
  if (!window.Create(L"Files - Gokapi", origin, size)) {
    ::OleUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(tray_mode == WindowsTrayMode::kWindowOnly);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::OleUninitialize();
  return EXIT_SUCCESS;
}
