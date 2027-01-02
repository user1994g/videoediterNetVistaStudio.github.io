"""Store checks do not require a publisher account or touch the Microsoft Store."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from netvista import is_store_package
from netvista.ffmpeg_engine import ffmpeg_executable, FFmpegError
from store_package import APP, LOGOS, REQUIRED_ASSETS, manifest, stage

try:
    from PySide6.QtGui import QImage
except ImportError:
    QImage = None


class StoreTests(unittest.TestCase):
    def test_package_identity(self):
        xml = manifest("Example.NetVista", "CN=Example", "A & B", "1.4.0.0")
        root = ET.fromstring(xml)
        self.assertEqual(root.find("{*}Identity").attrib, {
            "Name": "Example.NetVista", "Publisher": "CN=Example",
            "Version": "1.4.0.0", "ProcessorArchitecture": "x64"})
        self.assertEqual(root.findtext(".//{*}PublisherDisplayName"), "A & B")
        self.assertEqual(root.findtext(".//{*}DisplayName"), "NetVista Studio – Video Editor")
        self.assertEqual(root.find(".//{*}VisualElements").get("DisplayName"),
                         "NetVista Studio – Video Editor")
        self.assertEqual(root.find(".//{*}Application").get("Executable"), APP)
        self.assertEqual(root.find(".//{*}Capability").get("Name"), "runFullTrust")

    def test_invalid_identity_and_revision(self):
        for name, publisher, version in [
            ("NetVista Studio", "CN=Example", "1.4.0.0"),
            ("Example.NetVista", "invalid", "1.4.0.0"),
            ("Example.NetVista", "CN=Example", "1.4.0.1"),
            ("Example.NetVista", "CN=Example", "1.65536.0.0"),
        ]:
            with self.subTest(name=name, version=version), self.assertRaises(ValueError):
                manifest(name, publisher, "Example", version)

    @unittest.skipUnless(QImage, "Qt build dependencies not installed")
    def test_store_layout_and_media(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "source"
            target = Path(tmp) / "layout"
            target.mkdir()
            assets = source / "_internal" / "assets"
            assets.mkdir(parents=True)
            for name in REQUIRED_ASSETS:
                (assets / name).parent.mkdir(parents=True, exist_ok=True)
                (assets / name).write_bytes(b"fixture")
            (source / APP).write_bytes(b"fixture")
            (source / "unrelated-project").touch()
            media = Path("_internal/imageio_ffmpeg/binaries/ffmpeg-test.exe")
            (source / media).parent.mkdir(parents=True)
            (source / media).touch()
            with patch.object(sys, "platform", "win32"), patch.object(sys, "frozen", True, create=True), \
                    patch.object(sys, "executable", str(target / APP)):
                self.assertFalse(is_store_package())
                missing = assets / "game-runtime/engine.py"
                missing.unlink()
                with self.assertRaisesRegex(ValueError, "engine.py"):
                    stage(source, target, manifest("Example.Test", "CN=Test", "Test", "1.0.0.0"))
                missing.write_bytes(b"fixture")
                stage(source, target, manifest("Example.Test", "CN=Test", "Test", "1.0.0.0"))
                self.assertTrue(is_store_package())
                self.assertFalse((target / "unrelated-project").exists())
                for name, size in LOGOS.items():
                    icon = QImage(str(target / "Assets" / name))
                    self.assertEqual((icon.width(), icon.height()), (size, size))
                self.assertEqual(ffmpeg_executable(), str(target / media))
                (target / media).unlink()
                with self.assertRaises(FFmpegError):
                    ffmpeg_executable()
