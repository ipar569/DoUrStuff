#include <app_links/app_links_plugin_c_api.h>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <cwctype>
#include <functional>
#include <string>

#include "flutter_window.h"
#include "utils.h"

// The sign-in redirects of release and debug builds (SignInBuild in
// lib/app/account_sign_in.dart). The app itself ignores the other build's.
static const std::string kSignInCallbacks[] = {"app.dourstuff.dourstuff://",
                                               "app.dourstuff.probe://"};

// True when the only argument is a sign-in callback, as the shell passes it
// for a registered scheme.
static bool IsSignInCallback(const std::vector<std::string>& arguments) {
  if (arguments.size() != 1) return false;
  for (const std::string& callback : kSignInCallbacks) {
    std::string scheme = arguments[0].substr(0, callback.size());
    std::transform(scheme.begin(), scheme.end(), scheme.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    if (scheme == callback) return true;
  }
  return false;
}

// One event per executable path: the link plugin forwards only to a window
// of the same executable, so another copy must not count as the first one.
static std::wstring ReadyEventName() {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  std::wstring executable(path, length);
  std::transform(executable.begin(), executable.end(), executable.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
  return L"Local\\DoUrStuff.SignInCallback.Ready.1." +
         std::to_wstring(std::hash<std::wstring>{}(executable));
}

// Brings the window of another process of this executable to the front.
// False when it has none, or one that does not answer: it is still starting,
// or closing. With [any], a window that does not answer is shown too.
static bool ShowOpenWindow(bool any) {
  struct Search {
    wchar_t executable[MAX_PATH];
    HWND found;
  } search = {};
  ::GetModuleFileNameW(nullptr, search.executable, MAX_PATH);
  ::EnumWindows(
      [](HWND window, LPARAM parameter) -> BOOL {
        auto* search = reinterpret_cast<Search*>(parameter);
        wchar_t name[64] = {};
        ::GetClassNameW(window, name, 64);
        if (::wcscmp(name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) return TRUE;
        DWORD id = 0;
        ::GetWindowThreadProcessId(window, &id);
        HANDLE process =
            ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, id);
        if (!process) return TRUE;
        wchar_t path[MAX_PATH] = {};
        DWORD length = MAX_PATH;
        ::QueryFullProcessImageNameW(process, 0, path, &length);
        ::CloseHandle(process);
        if (::_wcsicmp(path, search->executable) != 0) return TRUE;
        search->found = window;
        return FALSE;
      },
      reinterpret_cast<LPARAM>(&search));
  if (!search.found) return false;
  // A closing window still exists while the engine shuts down.
  DWORD_PTR answer = 0;
  if (!::SendMessageTimeoutW(search.found, WM_NULL, 0, 0, SMTO_NORMAL, 1000,
                             &answer) &&
      !any) {
    return false;
  }
  // A window still hidden shows itself with its first frame.
  if (::IsWindowVisible(search.found)) {
    // Async: a window that does not respond must not hold this process.
    if (::IsIconic(search.found)) ::ShowWindowAsync(search.found, SW_RESTORE);
    ::SetForegroundWindow(search.found);
  }
  // It may have answered just before it closed.
  ::Sleep(500);
  return ::IsWindow(search.found);
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // A sign-in callback goes to the window already open, so one process owns
  // the sign-in record and the account profile. The first instance of this
  // executable creates the event and signals it once its window (and the
  // link plugin) exists. Never resend an ambiguous delivery. Only a build
  // that names a backend acts on the link.
  //
  // Any other launch shows the window already open. A second process would
  // reopen the account's file, which closes the account in the first.
  HANDLE ready =
      ::CreateEventW(nullptr, TRUE, FALSE, ReadyEventName().c_str());
  bool primary = ready && ::GetLastError() != ERROR_ALREADY_EXISTS;
  if (ready && !primary) {
    if (IsSignInCallback(command_line_arguments)) {
      const DWORD state = ::WaitForSingleObject(ready, 10000);
      ::CloseHandle(ready);
      if (state != WAIT_OBJECT_0) return EXIT_FAILURE;
      return SendAppLinkToInstance() ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    // Without a window the first instance is starting or closing. Once it
    // is gone, this one takes its place.
    const ULONGLONG deadline = ::GetTickCount64() + 10000;
    while (!primary) {
      const bool last = ::GetTickCount64() >= deadline;
      if (ShowOpenWindow(last)) {
        ::CloseHandle(ready);
        return EXIT_SUCCESS;
      }
      // Only the first instance keeps the event alive.
      ::CloseHandle(ready);
      if (last) return EXIT_FAILURE;
      ::Sleep(100);
      ready = ::CreateEventW(nullptr, TRUE, FALSE, ReadyEventName().c_str());
      if (!ready) return EXIT_FAILURE;
      primary = ::GetLastError() != ERROR_ALREADY_EXISTS;
    }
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

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"dourstuff", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  if (ready) ::SetEvent(ready);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (ready) ::CloseHandle(ready);
  return EXIT_SUCCESS;
}
