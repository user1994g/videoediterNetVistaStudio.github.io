"""Stage only the tested Windows build and use the SDK to create the Store upload."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent
APP = "NetVistaStudio.exe"
TITLE = "NetVista Studio – Video Editor"
LOGOS = {"StoreLogo.png": 50, "Square44x44Logo.png": 44, "Square150x150Logo.png": 150}
NS = "http://schemas.microsoft.com/appx/manifest/"
REQUIRED_ASSETS = (
    "NetVistaStudio.png", "home-video-coast.png", "home-photo-petals.png", "home-game-world.png",
    "home-modeling.png", "game-runtime/engine.py", "game-runtime/animation.py", "game-runtime/game.py",
    "game-runtime/requirements.txt", "game-runtime/index.html", "game-runtime/main.js", "game-runtime/runtime.mjs",
    "game-runtime/animation.mjs", "game-runtime/skin-three.mjs", "game-runtime/serve.mjs", "game-runtime/package.json",
    "game-native-runtime/main.cpp", "game-native-runtime/state_check.cpp", "game-native-runtime/runtime.hpp",
    "game-native-runtime/CMakeLists.txt", "game-native-runtime/THIRD_PARTY_NOTICES.md",
    "game-native-runtime/licenses/raylib-LICENSE.txt",
)


def manifest(name, publisher, display, version):
    if not re.fullmatch(r"[a-zA-Z0-9.-]{3,50}", name):
        raise ValueError("Use Package/Identity/Name, not the product title or Store ID.")
    if not publisher.startswith("CN=") or not publisher[3:].strip() or not display.strip():
        raise ValueError("Copy Publisher and PublisherDisplayName from Product identity.")
    if (not re.fullmatch(r"[1-9][0-9]{0,4}(?:\.(?:0|[1-9][0-9]{0,4})){2}\.0", version)
            or max(map(int, version.split("."))) > 65535):
        raise ValueError("Use a four-part Store package version ending in .0 (e.g. 1.4.0.0).")
    package = ET.Element("Package", {
        "xmlns": NS + "foundation/windows10", "xmlns:uap": NS + "uap/windows10",
        "xmlns:rescap": NS + "foundation/windows10/restrictedcapabilities",
        "IgnorableNamespaces": "uap rescap",
    })
    ET.SubElement(package, "Identity", Name=name, Publisher=publisher,
                  Version=version, ProcessorArchitecture="x64")
    properties = ET.SubElement(package, "Properties")
    ET.SubElement(properties, "DisplayName").text = TITLE
    ET.SubElement(properties, "PublisherDisplayName").text = display
    ET.SubElement(properties, "Logo").text = r"Assets\StoreLogo.png"
    ET.SubElement(ET.SubElement(package, "Dependencies"), "TargetDeviceFamily",
                  Name="Windows.Desktop", MinVersion="10.0.19041.0", MaxVersionTested="10.0.26100.0")
    ET.SubElement(ET.SubElement(package, "Resources"), "Resource", Language="en-US")
    app = ET.SubElement(ET.SubElement(package, "Applications"), "Application",
                        Id="NetVistaStudio", Executable=APP, EntryPoint="Windows.FullTrustApplication")
    ET.SubElement(app, "uap:VisualElements", DisplayName=TITLE,
                  Description="NetVista Studio for video, photos, games and 3D modelling", BackgroundColor="transparent",
                  Square44x44Logo=r"Assets\Square44x44Logo.png",
                  Square150x150Logo=r"Assets\Square150x150Logo.png")
    ET.SubElement(ET.SubElement(package, "Capabilities"), "rescap:Capability", Name="runFullTrust")
    ET.indent(package)
    return ET.tostring(package, encoding="utf-8", xml_declaration=True)


def stage(source, target, xml):
    from PySide6.QtCore import Qt
    from PySide6.QtGui import QImage

    runtime = source / "_internal"
    required = [source / APP] + [runtime / "assets" / asset for asset in REQUIRED_ASSETS]
    for path in required:
        if not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f"Missing or empty Studio component: {path.name}")
    if len(list((runtime / "imageio_ffmpeg" / "binaries").glob("ffmpeg*.exe"))) != 1:
        raise ValueError("Expected one bundled Windows FFmpeg executable.")
    output = target / "Assets"
    output.mkdir()
    image = QImage(str(ROOT / "assets" / "NetVistaStudio.png"))
    for filename, size in LOGOS.items():
        logo = image.scaled(size, size, Qt.AspectRatioMode.IgnoreAspectRatio,
                            Qt.TransformationMode.SmoothTransformation)
        if not logo.save(str(output / filename)):
            raise ValueError("Could not generate " + filename)
    (target / "AppxManifest.xml").write_bytes(xml)
    shutil.copy2(source / APP, target / APP)
    shutil.copytree(runtime, target / "_internal")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for param in ("makeappx", "name", "publisher", "display", "version"):
        parser.add_argument("--" + param, required=True)
    args = parser.parse_args()
    xml = manifest(args.name, args.publisher, args.display, args.version)
    dist = ROOT / "dist"
    destination = dist / f"NetVistaStudio-{args.version}-x64.msix"
    with tempfile.TemporaryDirectory(dir=dist) as tmp:
        layout = Path(tmp) / "layout"
        layout.mkdir()
        stage(dist / "NetVistaStudio", layout, xml)
        package = Path(tmp) / destination.name
        subprocess.run([args.makeappx, "pack", "/d", str(layout), "/p", str(package)], check=True)
        with ZipFile(package) as archive:
            required = {APP, "AppxManifest.xml", "AppxBlockMap.xml"}
            required.update(f"_internal/assets/{asset}" for asset in REQUIRED_ASSETS)
            missing = required - set(archive.namelist())
            if missing or archive.testzip() is not None:
                raise ValueError(f"Incomplete or damaged MSIX. Missing: {sorted(missing)}")
        package.replace(destination)
    print(f"Microsoft Store upload (unsigned): {destination}")


if __name__ == "__main__":
    main()
