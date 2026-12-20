"""Run in a freshly built development project. No shell registration or backend."""
import ctypes
from ctypes import wintypes
import os
from pathlib import Path
import subprocess
import time


READY = r"Local\DoUrStuff.DevelopmentCallback.Ready.1"
CALLBACK = "app.dourstuff.probe://auth/callback?attempt=synthetic&code="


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
        started = time.monotonic()
        assert subprocess.run([exe, CALLBACK], timeout=20).returncode == 1
        assert time.monotonic() - started >= 9, "Forwarder gave up before readiness timeout"
        assert not events.exists(), "Failed forward started another engine"
    finally:
        kernel.CloseHandle(gate)

    waiting = kernel.CreateEventW(None, True, False, r"Local\DoUrStuff.CallbackTest.Waiting")
    assert waiting and ctypes.get_last_error() != 183
    resume = kernel.CreateEventW(None, True, False, r"Local\DoUrStuff.CallbackTest.Resume")
    assert resume and ctypes.get_last_error() != 183
    kernel.SetEvent.argtypes = [wintypes.HANDLE]
    test_env = dict(os.environ, DOURSTUFF_CALLBACK_ROUTING_TEST="1")
    with subprocess.Popen([exe], env=test_env) as primary:
        try:
            def startup_event():
                handle = kernel.OpenEventW(0x00100000, False, READY)  # SYNCHRONIZE
                if not handle:
                    return False
                try:
                    assert kernel.WaitForSingleObject(handle, 0) == 258
                    return True
                finally:
                    kernel.CloseHandle(handle)

            wait_until(startup_event)
            first = CALLBACK + "startup%2froute%2Bvalue"
            second = CALLBACK + "warm%2Froute%2bvalue"
            (fixture / "expected-route").write_text(first)
            with subprocess.Popen([exe, first], env=test_env) as secondary:
                try:
                    assert kernel.WaitForSingleObject(waiting, 5000) == 0
                    assert not events.exists(), "Primary entered Dart before release"
                    assert kernel.SetEvent(resume)
                    assert secondary.wait(timeout=20) == 0
                finally:
                    if secondary.poll() is None:
                        secondary.terminate()
            expected = [f"{primary.pid} Receiver started", f"{primary.pid} Ready"]
            for count in (1, 2):
                if count == 2:
                    (fixture / "expected-route").write_text(second)
                    subprocess.run([exe, second], check=True, timeout=20)
                expected.append(f"{primary.pid} Synthetic route exact=true")
                expected.append(f"{primary.pid} Callback ignored")
                wait_until(lambda: events.exists() and events.read_text().splitlines() == expected)
            print("Timed-out forward exited before Dart. Startup and warm forwards reached one primary.")
        finally:
            primary.terminate()
            kernel.CloseHandle(waiting)
            kernel.CloseHandle(resume)


if __name__ == "__main__":
    main()
