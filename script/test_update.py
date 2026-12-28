"""Exercise Sparkle's real updater using disposable bundles on loopback only."""
import functools
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import plistlib
import shutil
from subprocess import check_call, check_output, run
import tempfile
import threading
import time
import uuid

os.chdir(Path(__file__).resolve().parent.parent)
sparkle = Path("work/sparkle").resolve()
check_call(["./script/sparkle.sh"])


def install_trial(root):
    web = root / "web"
    web.mkdir()
    handler = functools.partial(SimpleHTTPRequestHandler, directory=str(web))
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        url = f"http://127.0.0.1:{server.server_port}/"
        threading.Thread(target=server.serve_forever, daemon=True).start()
        app = root / "Stickie.app"
        contents = app / "Contents"
        executable = contents / "MacOS/Stickie"
        executable.parent.mkdir(parents=True)
        shutil.copytree(sparkle / "Sparkle.framework", contents / "Frameworks/Sparkle.framework",
                        symlinks=True)
        with open("Resources/Info.plist", "rb") as f:
            settings = plistlib.load(f)
        target = "arm64-apple-macosx" + settings["LSMinimumSystemVersion"]
        check_call(["xcrun", "swiftc", "-parse-as-library", "-target", target,
                    "-module-cache-path", "work/mac/cache", "-F", sparkle, "-framework", "Sparkle",
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                    "Tests/UpdateTrial.swift", "Sources/App/Updates.swift",
                    "Sources/Models/Localization.swift", "-o", executable])
        keys = check_output([executable, "--generate-test-key"])
        assert len(keys) == 88
        settings.update(CFBundleIdentifier="local.stickerbridge.updateTrial." + uuid.uuid4().hex,
                        SUPublicEDKey=keys[44:].decode(), SUFeedURL=url + "appcast.xml")
        info = contents / "Info.plist"
        for version in ("10", "9"):
            if version == "9":
                # Install the previous bundle name and executable to exercise the rename.
                app = app.rename(root / "贴纸桥.app")
                contents = app / "Contents"
                info = contents / "Info.plist"
                executable = (contents / "MacOS/Stickie").rename(contents / "MacOS/StickerBridge")
                settings.update(CFBundleName="贴纸桥", CFBundleDisplayName="贴纸桥",
                                CFBundleExecutable="StickerBridge")
            settings.update(CFBundleVersion=version, CFBundleShortVersionString="1.3.1" if version == "10" else "1.3.0")
            with info.open("wb") as f:
                plistlib.dump(settings, f)
            check_call(["codesign", "--force", "--sign", "-", "--timestamp=none", app])
            if version == "10":
                check_call(["/usr/bin/python3", "script/archive_app.py", app, web / "trial.zip"])
                run([sparkle / "bin/generate_appcast", "--ed-key-file", "-",
                     "--download-url-prefix", url, web], input=keys[:44], check=True)
        check_call([executable, "--preferences"], timeout=20)
        check_call([executable], timeout=55)
        for _ in range(120):
            bundles = list(root.glob("*.app"))
            if len(bundles) == 1 and (bundles[0] / "Contents/Info.plist").is_file():
                app = bundles[0]
                installed = plistlib.loads((app / "Contents/Info.plist").read_bytes())
                if installed["CFBundleVersion"] != "10":
                    time.sleep(0.25)
                    continue
                assert installed["CFBundleName"] == "Stickie"
                assert installed["CFBundleExecutable"] == "Stickie"
                assert (app / "Contents/MacOS/Stickie").is_file()
                check_call(["codesign", "--verify", "--strict", "--deep", app])
                print("PASS downloaded signed update and installed build 9 → 10 on quit:", app.name)
                break
            time.sleep(0.25)
        else:
            raise RuntimeError("Test bundle did not update")
        server.shutdown()


with tempfile.TemporaryDirectory(prefix="StickerBridge-Update-", dir=Path("work").resolve()) as temp:
    install_trial(Path(temp))
