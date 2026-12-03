"""Run in a freshly built development project. No shell registration or backend."""
import ctypes
from ctypes import wintypes
from pathlib import Path
import subprocess
import time


READY = r"Local\DoUrStuff.DevelopmentCallback.Ready.1"
CALLBACK = "app.dourstuff.probe://auth/callback?attempt=synthetic"


def wait_until(check):
    deadline = time.monotonic() + 30
    while not check():
        if time.monotonic() >= deadline:
            raise RuntimeError("Timed out waiting for receiver evidence")
        time.sleep(0.01)


def main():
    exe = Path("build/windows/x64/runner/Debug/dourstuff.exe").resolve(strict=True)
    fixture = exe.parent / "development-callback"
    fixture.mkdir(exist_ok=False)
    (fixture / "public-client-key").write_text("synthetic-unused")
    events = fixture / "events"
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateEventW.argtypes = [wintypes.LPVOID, wintypes.BOOL, wintypes.BOOL, wintypes.LPCWSTR]
    kernel.CreateEventW.restype = wintypes.HANDLE
    kernel.OpenEventW.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.LPCWSTR]
    kernel.OpenEventW.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]

    gate = kernel.CreateEventW(None, True, False, READY)
    assert gate and ctypes.get_last_error() != 183, "A development receiver is already running"
    try:
        assert subprocess.run([exe, CALLBACK], timeout=20).returncode == 1
        assert not events.exists(), "Failed forward started another engine"
    finally:
        kernel.CloseHandle(gate)

    with subprocess.Popen([exe]) as primary:
        try:
            def startup_event():
                handle = kernel.OpenEventW(0x00100000, False, READY)  # SYNCHRONIZE
                if not handle:
                    return False
                try:
                    assert kernel.WaitForSingleObject(handle, 0) == 258, "Missed startup interval"
                    return True
                finally:
                    kernel.CloseHandle(handle)

            wait_until(startup_event)
            subprocess.run([exe, CALLBACK], check=True, timeout=20)
            expected = [f"{primary.pid} Receiver started", f"{primary.pid} Ready"]
            for count in (1, 2):
                if count == 2:
                    subprocess.run([exe, CALLBACK], check=True, timeout=20)
                expected.append(f"{primary.pid} Callback ignored")
                wait_until(lambda: events.exists() and events.read_text().splitlines() == expected)
            print("Timed-out forward exited before Dart. Startup and warm forwards reached one primary.")
        finally:
            primary.terminate()


if __name__ == "__main__":
    main()
