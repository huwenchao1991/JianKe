"""Build a signed native app and a drag-install DMG. Python dependencies are for packaging only."""
from pathlib import Path
import os
import plistlib
import subprocess
import sys
import tempfile
import zipfile

root = Path(__file__).resolve().parent
out = root / "output"
build = out / "JianKeBuild"
deps = build / "packaging"

def run(*args):
    subprocess.run(args, cwd=root, check=True)

def package(work):
    app = work / "简刻.app"
    run(root / "ai_build_jianke.sh", "test", work)
    if not (deps / "dmgbuild-2.0.0.dist-info").is_dir():
        run(sys.executable, "-m", "pip", "install", "--target", deps,
            "dmgbuild==2.0.0", "ds_store==1.3.4", "mac_alias==2.2.4")
    sys.path.insert(0, str(deps))
    import dmgbuild
    version = plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    volume = "简刻 " + version
    final = out / f"简刻-{version}-arm64.dmg"
    run("swiftc", "-module-cache-path", build / "modules", "ai_jianke_background.swift", "-o", build / "background")
    run(build / "background", build)
    with tempfile.TemporaryDirectory(dir=work) as temp:
        image = Path(temp) / final.name
        dmgbuild.build_dmg(str(image), volume, settings={
            "format": "UDZO", "filesystem": "HFS+", "size": "32m", "shrink": False,
            "files": [str(app)], "symlinks": {"Applications": "/Applications"},
            "window_rect": ((280, 160), (660, 422)), "default_view": "icon-view",
            "background": str(build / "installer.png"),
            "icon_locations": {app.name: (160, 202), "Applications": (500, 202)},
            "icon_size": 112.0, "text_size": 14.0,
            "show_toolbar": False, "show_sidebar": False, "show_status_bar": False,
            "show_pathbar": False, "show_tab_view": False, "show_item_info": False,
        })
        run("hdiutil", "verify", "-quiet", image)
        mount = work / "mount"
        mount.mkdir()
        run("hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-quiet",
            "-mountpoint", mount, image)
        try:
            run("codesign", "--verify", "--strict", "--verbose=2", mount / app.name)
            if os.readlink(mount / "Applications") != "/Applications":
                raise RuntimeError("Invalid Applications link")
            if not all((mount / n).is_file() for n in (".DS_Store", ".background.tiff")):
                raise RuntimeError("Missing Finder layout")
        finally:
            run("hdiutil", "detach", "-quiet", mount)
        os.replace(image, final)
    archive = out / f"简刻-{version}-源码.zip"
    project = root.parent
    sources = [
        *project.glob("Sources/JianKe/*/*.swift"),
        project / "Tests/JianKeTests.swift",
        project / "Resources/Info.plist",
        project / "README.md", project / ".gitignore", project / ".swift-format",
        root / "ai_jianke_icon.swift", root / "ai_jianke_background.swift",
        root / "ai_build_jianke.sh", root / "ai_deploy_jianke.swift",
        Path(__file__).resolve(),
        *(project / "ai_report/img" / name for name in ("tasks.png", "week.png", "rest.png")),
    ]
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as z:
        for src in sorted(sources):
            z.write(src, src.relative_to(project))
    print(final, final.stat().st_size, "bytes")

if __name__ == "__main__":
    build.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=build) as work:
        tempfile.tempdir = work
        package(Path(work))
