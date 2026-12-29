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

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // A sign-in callback goes to the window already open, so one process owns
  // the sign-in record and the account profile. The first instance of this
  // executable creates the event and signals it once its window (and the
  // link plugin) exists. Any other launch starts as before. Never resend an
  // ambiguous delivery. Only a build that names a backend acts on the link.
  HANDLE ready =
      ::CreateEventW(nullptr, TRUE, FALSE, ReadyEventName().c_str());
  const bool primary = ready && ::GetLastError() != ERROR_ALREADY_EXISTS;
  if (ready && !primary) {
    if (IsSignInCallback(command_line_arguments)) {
      const DWORD state = ::WaitForSingleObject(ready, 10000);
      ::CloseHandle(ready);
      if (state != WAIT_OBJECT_0) return EXIT_FAILURE;
      return SendAppLinkToInstance() ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    // Only the first instance keeps the event alive.
    ::CloseHandle(ready);
    ready = nullptr;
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
