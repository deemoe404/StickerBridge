"""Package the small signed bundle. Finder and other readers receive explicit UTF-8 names."""
import os
import stat
import sys
import zipfile
from pathlib import Path


def main():
    app = Path(sys.argv[1]).resolve(strict=True)
    destination = Path(sys.argv[2])
    assert app.name == "Stickie.app" and (app / "Contents/MacOS/Stickie").is_file()
    with zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=7) as z:
        for path in sorted(app.rglob("*")):
            if path.is_symlink():
                # Preserve the versioned framework layout for Finder and Sparkle.
                target = os.readlink(path)
                framework = app / "Contents/Frameworks/Sparkle.framework"
                if (os.path.isabs(target) or framework not in path.parents
                        or framework not in path.resolve(strict=True).parents):
                    raise ValueError("Unexpected link in app bundle")
                entry = zipfile.ZipInfo(path.relative_to(app.parent).as_posix())
                entry.create_system = 3
                entry.external_attr = (stat.S_IFLNK | 0o777) << 16
                z.writestr(entry, os.fsencode(target))
                continue
            if not (path.is_dir() or path.is_file()):
                raise ValueError("Unexpected bundle entry")
            z.write(path, path.relative_to(app.parent).as_posix())
    with zipfile.ZipFile(destination) as z:
        assert z.testzip() is None
        for entry in z.infolist():
            assert entry.filename.startswith("Stickie.app/")
            if not entry.filename.isascii():
                assert entry.flag_bits & 0x800
            if stat.S_ISLNK(entry.external_attr >> 16):
                assert z.read(entry) == os.fsencode(os.readlink(app.parent / entry.filename))
            elif not entry.is_dir():
                assert z.read(entry) == (app.parent / entry.filename).read_bytes()


if __name__ == "__main__":
    main()
