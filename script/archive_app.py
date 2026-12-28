"""Package the small signed bundle. Finder and other readers receive explicit UTF-8 names."""
import sys
import zipfile
from pathlib import Path


def main():
    app = Path(sys.argv[1])
    destination = Path(sys.argv[2])
    assert app.name == "贴纸桥.app" and (app / "Contents/MacOS/StickerBridge").is_file()
    with zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=7) as z:
        for path in sorted(app.rglob("*")):
            if path.is_symlink() or not (path.is_dir() or path.is_file()):
                raise ValueError("Unexpected bundle entry")
            z.write(path, path.relative_to(app.parent).as_posix())
    with zipfile.ZipFile(destination) as z:
        assert z.testzip() is None
        for entry in z.infolist():
            assert entry.flag_bits & 0x800
            if not entry.is_dir():
                assert z.read(entry) == (app.parent / entry.filename).read_bytes()


if __name__ == "__main__":
    main()
