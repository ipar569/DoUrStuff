#include <app_links/app_links_plugin_c_api.h>
#include <flutter/dart_project.h>
#include <windows.h>

#include "flutter_window.h"

// The startup regression test can hold the elected primary before Flutter
// initialization and observe a secondary that actually waited for readiness.
static bool RoutingTestEvent(const wchar_t* name, bool signal) {
  if (!GetEnvironmentVariableW(L"DOURSTUFF_CALLBACK_ROUTING_TEST", nullptr, 0)) {
    return true;
  }
  HANDLE event = OpenEventW(signal ? EVENT_MODIFY_STATE : SYNCHRONIZE, FALSE, name);
  if (!event) return false;
  const bool success = signal ? SetEvent(event) != FALSE
                              : WaitForSingleObject(event, 10000) == WAIT_OBJECT_0;
  CloseHandle(event);
  return success;
}

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int) {
  // A single kernel object elects the primary and signals plugin readiness.
  // The primary owns its handle until exit. Never resend an ambiguous delivery.
  HANDLE ready = CreateEventW(nullptr, TRUE, FALSE,
                              L"Local\\DoUrStuff.DevelopmentCallback.Ready.1");
  if (!ready) return EXIT_FAILURE;
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    DWORD state = WaitForSingleObject(ready, 100);
    if (state == WAIT_TIMEOUT) {
      if (!RoutingTestEvent(L"Local\\DoUrStuff.CallbackTest.Waiting", true)) return EXIT_FAILURE;
      state = WaitForSingleObject(ready, 9900);
    }
    if (state != WAIT_OBJECT_0) return EXIT_FAILURE;
    return SendAppLinkToInstance() ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  if (!RoutingTestEvent(L"Local\\DoUrStuff.CallbackTest.Resume", false)) return EXIT_FAILURE;
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return EXIT_FAILURE;
  flutter::DartProject project(L"data");
  FlutterWindow window(project);
  if (!window.Create(L"DoUrStuff callback test", {10, 10}, {720, 480})) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  if (!SetEvent(ready)) return EXIT_FAILURE;
  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  CoUninitialize();
  return EXIT_SUCCESS;
}
