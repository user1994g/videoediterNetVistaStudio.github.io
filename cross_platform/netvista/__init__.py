"""NetVista Studio portable Windows/Linux edition."""

import sys
from pathlib import Path

__version__ = "1.5.0"


def is_store_package() -> bool:
    """Our MSIX places the frozen executable next to the package manifest."""
    return (sys.platform == "win32" and getattr(sys, "frozen", False)
            and Path(sys.executable).with_name("AppxManifest.xml").is_file())
