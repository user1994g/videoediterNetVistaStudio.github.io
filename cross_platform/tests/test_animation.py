from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from copy import deepcopy
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from netvista.animation import ClipAnimation, CURVES
from netvista.model import Project, ProjectHistory, TimelineClip
from netvista.ffmpeg_engine import ExportOptions, ExportProcess, ffmpeg_executable, render_frame


class SourceAnimationTests(unittest.TestCase):
    def test_key_uses_ungraded_source_for_preview_and_export(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            ffmpeg = ffmpeg_executable()
            project = Project()
            for number, colour in enumerate(("blue", "lime")):
                source = str(root / f"{colour}.mp4")
                subprocess.run([ffmpeg, "-loglevel", "error", "-f", "lavfi", "-i",
                                f"color={colour}:s=160x90:d=1:r=20", "-c:v", "libx264", source], check=True)
                asset = project.add_asset(source, "video", 1, False)
                clip = project.clip(project.add_to_timeline(asset, start=0, video_track=number)[0])
            clip.effects.update(ultraKey={"enabled": True}, monochromeAmount=1,
                                sepiaAmount=.5, vignetteIntensity=.25)
            clip.raw["colorExtras"] = dict(exposure=.2, tint=10, hue=80, vibrance=.1)
            output, preview = str(root / "key.mp4"), str(root / "key.png")
            ExportProcess().run(project, ExportOptions(output, 320, 180, 20, "H.264", include_audio=False))
            render_frame(project, .3, preview)
            for path in (output, preview):
                raw = subprocess.check_output([ffmpeg, "-loglevel", "error", "-i", path, "-frames:v", "1",
                                               "-vf", "scale=1:1", "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"])
                self.assertGreater(raw[2], 215)
                self.assertLess(max(raw[:2]), 28)

    def test_all_five_curves_use_the_original_source_clock(self):
        expected = {"hold": 0, "linear": .25, "easeIn": .015625,
                    "easeOut": .578125, "easeInOut": .15625}
        for curve in CURVES:
            animation = ClipAnimation()
            animation.upsert("opacity", 2, 0, curve); animation.upsert("opacity", 4, 1)
            self.assertAlmostEqual(animation.value("opacity", 2.5, 1), expected[curve])
            self.assertEqual(animation.value("opacity", 0, 1), 0)
            self.assertEqual(animation.value("opacity", 8, 0), 1)
            reloaded = ClipAnimation.from_dict(animation.to_dict(1.5), 1.5)
            self.assertEqual(reloaded.frames("opacity"), animation.frames("opacity"))
            self.assertAlmostEqual(reloaded.value("opacity", 2.5, 1), expected[curve])

    def test_mac_schema_trim_split_duplicate_save_and_history_keep_the_same_source_curve(self):
        project = Project(); asset = project.add_asset("/tmp/test.mp4", "video", 8, False)
        clip = project.clip(project.add_to_timeline(asset)[0]); clip.in_point, clip.out_point, clip.timeline_start = 2, 7, 4
        clip.animation.upsert("opacity", 2, 0, "easeInOut"); clip.animation.upsert("opacity", 6, 1)
        original = deepcopy(clip.animation.frames("opacity")); clip.in_point = 3
        saved = clip.to_dict()["animation"]; self.assertEqual(saved["channels"][0]["keyframes"][0]["time"], -1)
        self.assertEqual(TimelineClip.from_dict(clip.to_dict()).animation.frames("opacity"), original)
        history = ProjectHistory(); history.remember(project)
        right = project.clip(project.split_at(6, [clip.id], False)[0])
        self.assertEqual(right.in_point, 5); self.assertEqual(right.animation.frames("opacity"), original)
        self.assertEqual(right.value("opacity", 5.25), clip.value("opacity", 5.25))
        copied = project.clip(project.duplicate_clip(right.id, False)[0]); self.assertEqual(copied.animation.frames("opacity"), original)
        copied.animation.upsert("opacity", 5, .3); self.assertEqual(right.animation.frames("opacity"), original)
        restored = history.undo(project); self.assertEqual(len(restored.timeline), 1); self.assertEqual(restored.timeline[0].animation.frames("opacity"), original)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "native.netvistastudio"; project.save(path); reopened = Project.load(path)
            self.assertEqual(reopened.timeline[0].animation.frames("opacity"), original)
            data = json.loads(path.read_text()); frame = data["timeline"][0]["animation"]["channels"][0]["keyframes"][0]
            self.assertEqual(set(frame), {"id", "time", "value", "interpolation"})

    def test_invalid_animation_rejects_without_mutating_the_curve(self):
        animation = ClipAnimation(); animation.upsert("opacity", 0, .25); original = animation.to_dict(0)
        for value in [float("nan"), float("inf"), True, "0.5"]:
            with self.assertRaises(ValueError): animation.upsert("opacity", 1, value)
            self.assertEqual(animation.to_dict(0), original)
        invalid = deepcopy(original); invalid["channels"][0]["keyframes"][0]["interpolation"] = "unknown"
        with self.assertRaises(ValueError): ClipAnimation.from_dict(invalid, 0)

    def test_actual_frames_animate_motion_opacity_and_primary_grade_in_preview_and_export(self):
        with tempfile.TemporaryDirectory(prefix="netvista-animation-") as folder:
            ffmpeg = ffmpeg_executable(); source = str(Path(folder) / "red.mp4")
            subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i",
                            "color=red:s=80x40:d=2:r=20", "-c:v", "libx264", source], check=True)
            def frame_pixels(path, seconds=None):
                command = [ffmpeg, "-hide_banner", "-loglevel", "error"]
                if seconds is not None: command += ["-ss", str(seconds)]
                command += ["-i", path, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"]
                return subprocess.check_output(command)
            def pixel(raw, width, x, y):
                offset = (y * width + x) * 3; return tuple(raw[offset:offset+3])
            cases = {
                "opacity": (0, 1), "scale": (.25, 1), "rotation": (0, 90),
                "positionX": (-.5, .5), "positionY": (-.5, .5),
                "brightness": (-.5, 0), "contrast": (0, 1), "saturation": (0, 1),
            }
            for prop, (first, second) in cases.items():
                with self.subTest(property=prop):
                    project = Project(); asset = project.add_asset(source, "video", 2, False)
                    clip = project.clip(project.add_to_timeline(asset)[0]); clip.in_point, clip.out_point = .25, 1.75
                    clip.animation.upsert(prop, .25, first, "hold"); clip.animation.upsert(prop, 1.0, second, "linear")
                    output = str(Path(folder) / f"{prop}.mp4")
                    ExportProcess().run(project, ExportOptions(output, 320, 180, 20, "H.264", quality=18, include_audio=False, preset="ultrafast"))
                    early, late = frame_pixels(output, .15), frame_pixels(output, 1.0)
                    center_early, center_late = pixel(early, 320, 160, 90), pixel(late, 320, 160, 90)
                    if prop == "opacity": self.assertLess(max(center_early), 12); self.assertGreater(center_late[0], 220)
                    elif prop == "scale": self.assertLess(max(pixel(early, 320, 40, 90)), 12); self.assertGreater(pixel(late, 320, 40, 90)[0], 220)
                    elif prop == "rotation": self.assertGreater(pixel(early, 320, 40, 90)[0], 220); self.assertLess(max(pixel(late, 320, 40, 90)), 12)
                    elif prop == "positionX": self.assertGreater(pixel(early, 320, 40, 90)[0], 220); self.assertLess(max(pixel(late, 320, 40, 90)), 12)
                    elif prop == "positionY": self.assertLess(max(pixel(early, 320, 160, 20)), 12); self.assertGreater(pixel(late, 320, 160, 20)[0], 220)
                    elif prop == "brightness": self.assertGreater(center_late[0], center_early[0] + 75)
                    elif prop == "contrast": self.assertGreater(center_early[1], center_late[1] + 35); self.assertGreater(center_early[2], center_late[2] + 35)
                    elif prop == "saturation": self.assertLess(max(center_early) - min(center_early), 15); self.assertGreater(center_late[0] - center_late[2], 180)
                    preview = str(Path(folder) / f"{prop}.png"); render_frame(project, .15, preview)
                    actual_preview = pixel(frame_pixels(preview), 640, 320, 180)
                    for a, b in zip(actual_preview, center_early): self.assertLess(abs(a-b), 16)


if __name__ == "__main__": unittest.main()
