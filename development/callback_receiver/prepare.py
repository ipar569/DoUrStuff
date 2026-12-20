"""Stage the development app in a fresh .tools child, using the current runners."""
from pathlib import Path
import argparse
import shutil
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("name", help="New directory name under .tools")
    name = parser.parse_args().name
    if not name.isascii() or not name.replace("-", "").isalnum():
        parser.error("Use letters, numbers and hyphens for the directory name")
    source = Path(__file__).resolve().parent
    root = source.parents[1]
    dest = root / ".tools" / name
    dest.mkdir(parents=True, exist_ok=False)
    paths = subprocess.check_output(
        ["git", "ls-files", "-z", "android", "windows", ".metadata"],
        cwd=root,
    ).decode().split("\0")
    for entry in filter(None, paths):
        (dest / entry).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / entry, dest / entry)
    for entry in ("pubspec.yaml", "pubspec.lock", "analysis_options.yaml"):
        shutil.copyfile(source / entry, dest / entry)
    shutil.copytree(source / "lib", dest / "lib")
    shutil.copyfile(source / "main.cpp", dest / "windows/runner/main.cpp")
    shutil.copyfile(source / "AndroidManifest.xml", dest / "android/app/src/debug/AndroidManifest.xml")
    config = dest / "android/app/build.gradle.kts"
    original = 'applicationId = "app.dourstuff.dourstuff"'
    gradle = config.read_text()
    if gradle.count(original) != 1:
        raise ValueError("Review the guest application ID before staging the receiver")
    config.write_text(gradle.replace(original, 'applicationId = "app.dourstuff.callbackprobe"'))
    print(dest)


if __name__ == "__main__":
    main()
