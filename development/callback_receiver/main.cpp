#include <app_links/app_links_plugin_c_api.h>
#include <flutter/dart_project.h>
#include <windows.h>

#include "flutter_window.h"

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int) {
  // A single kernel object elects the primary and signals plugin readiness.
  // The primary owns its handle until exit. Never resend an ambiguous delivery.
  HANDLE ready = CreateEventW(nullptr, TRUE, FALSE,
                              L"Local\\DoUrStuff.DevelopmentCallback.Ready.1");
  if (!ready) return EXIT_FAILURE;
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    if (WaitForSingleObject(ready, 10000) != WAIT_OBJECT_0) return EXIT_FAILURE;
    return SendAppLinkToInstance() ? EXIT_SUCCESS : EXIT_FAILURE;
  }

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
