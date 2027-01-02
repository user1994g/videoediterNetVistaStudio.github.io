"""Capture the actual Windows editor widgets with example media and no account."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

PORTABLE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PORTABLE))
from netvista.ffmpeg_engine import ffmpeg_executable, probe_media, render_frame


def sample_project(project, folder):
    project.title = "Light and Land"
    shots = []
    for artwork, name in (("video-coast", "Coast"), ("photo-petals", "Petals"),
                          ("game-world", "Island")):
        source = PORTABLE.parent / "assets" / f"home-{artwork}.png"
        movie = folder / f"{name}.mp4"
        # Encode slides with silent audio so the linked tracks are genuine.
        subprocess.run([
            ffmpeg_executable(), "-nostdin", "-loglevel", "error",
            "-loop", "1", "-framerate", "12", "-i", str(source),
            "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
            "-t", "5", "-vf", "scale=1280:720:force_original_aspect_ratio=increase,crop=1280:720",
            "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p",
            "-c:a", "aac", str(movie),
        ], check=True, timeout=60)
        info = probe_media(str(movie))
        if not info.has_video or not info.has_audio:
            raise RuntimeError(f"Could not read sample video and audio: {name}")
        asset = project.add_asset(movie, "video", info.duration, info.has_audio)
        clip_id, _ = project.add_to_timeline(asset)
        shots.append(project.clip(clip_id))
    shots[1].saturation = 1.1
    shots[1].contrast = 1.05
    for time, scale in ((0, 1.0), (2.5, 1.15), (4.9, 1.0)):
        shots[2].animation.upsert("scale", time, scale, "easeInOut")
    return shots


def main():
    os.environ["QT_QPA_PLATFORM"] = "offscreen"
    from PySide6.QtWidgets import QApplication
    from netvista.main_window import MainWindow

    destination = Path(sys.argv[1])
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="netvista-screens-") as storage:
        os.environ["XDG_DATA_HOME"] = os.environ["APPDATA"] = storage
        folder = Path(storage)
        app = QApplication([])
        app.setStyle("Fusion")
        window = MainWindow()
        try:
            coast, petals, island = sample_project(window.project, folder)
            window.refresh_everything()
            window.show()
            window.resize(1600, 1000)
            window.show_home()
            app.processEvents()
            if not window.grab().save(str(destination / "0-Studio.png")):
                raise RuntimeError("Could not capture Studio Home")
            for key in ("game", "model", "photo"):
                panel = window.launch_workspace(key)
                panel.resize(1600, 1000)
                if key == "game":
                    panel.create("3D", True)
                    panel.saved = panel.project.copy()
                elif key == "model":
                    panel.add_dragon()
                    panel.saved = panel.revision
                else:
                    panel.open_project(PORTABLE.parent / "assets" / "home-photo-petals.png")
                app.processEvents()
                if not panel.grab().save(str(destination / f"5-{key}.png")):
                    raise RuntimeError(f"Could not capture {key}")
                panel.close()
            window.animation_panel.property.setCurrentIndex(
                window.animation_panel.property.findData("scale"))
            for number, (page, clip) in enumerate(
                    (("Edit", coast), ("Color", petals), ("Effects", island), ("Export", coast)), 1):
                window.show_page(page)
                position = clip.timeline_start + 2.5
                window.timeline.selected_id = clip.id
                window.timeline.set_playhead(position)
                window.select_clip(clip.id)
                # Use the same frame path as scrubbing, synchronously for capture.
                window.frame_timer.stop()
                path = render_frame(window.project, position, str(folder / f"{page}.png"))
                window.frame_ready(path, window.preview_revision, position)
                app.processEvents()
                if window.frame_view.image.isNull() or not window.frame_view.isVisible():
                    raise RuntimeError(f"No rendered preview for {page}")
                shot = window.grab()
                if shot.width() < 1366 or shot.height() < 768:
                    raise RuntimeError(f"Unexpected screenshot size for {page}: {shot.size()}")
                if not shot.save(str(destination / f"{number}-{page}.png")):
                    raise RuntimeError(f"Could not write screenshot for {page}")
        finally:
            window.project_dirty = False
            window.close()


if __name__ == "__main__":
    main()
