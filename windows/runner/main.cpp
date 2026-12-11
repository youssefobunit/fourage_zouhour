#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <memory>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kInstanceMutex[] = L"Local\\ForageZouhour.Workshop";

void ActivateWindow(HWND window) {
  if (::IsIconic(window)) {
    ::ShowWindowAsync(window, SW_RESTORE);
  }
  if (!::SetForegroundWindow(window)) {
    FLASHWINFO flash{sizeof(FLASHWINFO), window, FLASHW_TRAY, 3, 0};
    ::FlashWindowEx(&flash);
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, kInstanceMutex);
  const DWORD mutex_status = ::GetLastError();
  if (!mutex) return EXIT_FAILURE;
  const std::unique_ptr<void, decltype(&::CloseHandle)> lock(mutex,
                                                            &::CloseHandle);
  if (mutex_status == ERROR_ALREADY_EXISTS) {
    bool acquired = false;
    // The first process can hold the mutex before its window exists.
    for (int attempt = 0; attempt < 60; ++attempt) {
      if (HWND existing = Win32Window::FindExistingWindow()) {
        ActivateWindow(existing);
        return EXIT_SUCCESS;
      }
      const DWORD wait = ::WaitForSingleObject(mutex, 50);
      if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) {
        acquired = true;
        break;
      }
      if (wait != WAIT_TIMEOUT) return EXIT_FAILURE;
    }
    if (!acquired) return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"forage", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
