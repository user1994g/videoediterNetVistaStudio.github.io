"""Mac-compatible clip animation, evaluated on the original source clock.

Mac files store clip-local ``time``. In memory it is source time, so changing an
In point, cutting or moving a clip cannot move its curves to another picture.
Only the file boundary subtracts/adds the current In point.
"""
from __future__ import annotations

import math
import uuid
from copy import deepcopy
from dataclasses import dataclass, field
from typing import Any


PROPERTIES = {
    "positionX": ("Position X", -2.0, 2.0, 0.0),
    "positionY": ("Position Y", -2.0, 2.0, 0.0),
    "scale": ("Scale / Zoom", 0.01, 8.0, 1.0),
    "rotation": ("Rotation", -360.0, 360.0, 0.0),
    "opacity": ("Opacity", 0.0, 1.0, 1.0),
    "brightness": ("Brightness", -1.0, 1.0, 0.0),
    "contrast": ("Contrast", 0.0, 4.0, 1.0),
    "saturation": ("Saturation", 0.0, 4.0, 1.0),
}
CURVES = {"hold": "Hold", "linear": "Linear", "easeIn": "Ease In",
          "easeOut": "Ease Out", "easeInOut": "Ease In / Out"}
KEYFRAME_EPSILON = 1 / 60
MAX_PROPERTY_KEYS = 2000
MAX_CLIP_KEYS = 10000
MAX_PROJECT_KEYS = 100000


def _number(value: Any) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError("Animation times and values must be finite numbers.")
    try:
        number = float(value)
    except (ValueError,OverflowError) as error:
        raise ValueError("Animation times and values must be finite numbers.") from error
    if not math.isfinite(number): raise ValueError("Animation times and values must be finite numbers.")
    return number


def _uuid(value: Any) -> str:
    if not isinstance(value, str):
        raise ValueError("Keyframes need a valid identifier.")
    try:
        if str(uuid.UUID(value)).upper() != value.upper():
            raise ValueError()
    except (ValueError, AttributeError) as error:
        raise ValueError("Keyframes need a valid identifier.") from error
    return value


@dataclass
class ClipAnimation:
    # Keyframe ``time`` here means source seconds, not the saved local clock.
    _channels: list[dict[str, Any]] = field(default_factory=list, repr=False)
    _raw: dict[str, Any] = field(default_factory=dict, repr=False)

    @classmethod
    def from_dict(cls, value: Any, in_point: float) -> "ClipAnimation":
        if value is None:
            return cls()
        if not isinstance(value, dict) or not isinstance(value.get("channels", []), list):
            raise ValueError("Animation must contain Mac-compatible property channels.")
        if len(value.get("channels",[])) > 128: raise ValueError("Too many animation property channels.")
        for channel in value.get("channels",[]):
            if not isinstance(channel,dict) or not isinstance(channel.get("keyframes",[]),list) or len(channel.get("keyframes",[])) > MAX_PROPERTY_KEYS:
                raise ValueError("Animation exceeds 2,000 keys per property or has an invalid channel.")
        candidate = deepcopy(value.get("channels", []))
        for channel in candidate:
            if not isinstance(channel, dict) or not isinstance(channel.get("keyframes", []), list):
                raise ValueError("Invalid animation property channel.")
            for frame in channel.get("keyframes", []):
                if not isinstance(frame, dict):
                    raise ValueError("Invalid animation keyframe.")
                frame["time"] = _number(frame.get("time")) + in_point
        result = cls(candidate,{key:deepcopy(item) for key,item in value.items() if key != "channels"})
        result.validate()
        return result

    def validate(self) -> None:
        if len(self._channels) > 128 or self.count > MAX_CLIP_KEYS:
            raise ValueError("Animation exceeds 10,000 keys per clip.")
        properties: set[str] = set()
        for channel in self._channels:
            prop = channel.get("property")
            if not isinstance(prop, str) or not prop or prop in properties:
                raise ValueError("Animation channels need distinct properties.")
            properties.add(prop)
            frames = channel.get("keyframes", [])
            if len(frames) > MAX_PROPERTY_KEYS:
                raise ValueError("Animation exceeds 2,000 keys per property.")
            identifiers: set[str] = set()
            previous = None
            for frame in sorted(frames, key=lambda item: _number(item.get("time"))):
                source = _number(frame.get("time")); value = _number(frame.get("value"))
                key = _uuid(frame.get("id")).upper()
                if source < 0 or source > 1e9 or abs(value) > 1e9 or key in identifiers or source == previous:
                    raise ValueError("Animation contains duplicate or out-of-range keys.")
                if frame.get("interpolation") not in CURVES:
                    raise ValueError("Animation has an unsupported interpolation curve.")
                identifiers.add(key); previous = source

    @property
    def count(self) -> int:
        return sum(len(channel.get("keyframes", [])) for channel in self._channels)

    def frames(self, prop: str) -> list[dict[str, Any]]:
        channel = next((channel for channel in self._channels if channel.get("property") == prop), None)
        return sorted(deepcopy(channel.get("keyframes", [])), key=lambda frame: frame["time"]) if channel else []

    def unsupported_properties(self) -> list[str]:
        return [channel["property"] for channel in self._channels if channel["keyframes"] and channel["property"] not in PROPERTIES]

    def to_dict(self, in_point: float) -> dict[str, Any]:
        self.validate()
        result = deepcopy(self._raw)
        result["channels"] = deepcopy(self._channels)
        for channel in result["channels"]:
            for frame in channel["keyframes"]:
                frame["time"] -= in_point
        return result

    def value(self, prop: str, source_time: float, fallback: float) -> float:
        frames = self.frames(prop)
        if not frames:
            return fallback
        previous = next((frame for frame in reversed(frames) if frame["time"] <= source_time + KEYFRAME_EPSILON), None)
        if previous is None:
            return frames[0]["value"]
        following = next((frame for frame in frames if frame["time"] > previous["time"] + KEYFRAME_EPSILON), None)
        if following is None or previous["interpolation"] == "hold":
            return previous["value"]
        u = max(0.0, min(1.0, (source_time - previous["time"]) / (following["time"] - previous["time"])))
        curve = previous["interpolation"]
        if curve == "easeIn":
            u = u ** 3
        elif curve == "easeOut":
            u = 1 - (1 - u) ** 3
        elif curve == "easeInOut":
            u = u * u * (3 - 2 * u)
        return previous["value"] + (following["value"] - previous["value"]) * u

    def upsert(self, prop: str, source_time: float, value: float, curve: str = "linear") -> None:
        if prop not in PROPERTIES or curve not in CURVES:
            raise ValueError("Choose a supported animation property and curve.")
        source_time, value = _number(source_time), _number(value)
        if source_time < 0 or not PROPERTIES[prop][1] <= value <= PROPERTIES[prop][2]:
            raise ValueError("The keyframe value is outside this property's range.")
        candidate = deepcopy(self)
        channel = next((channel for channel in candidate._channels if channel["property"] == prop), None)
        if channel is None:
            channel = {"property": prop, "keyframes": []}; candidate._channels.append(channel)
        existing = next((frame for frame in channel["keyframes"] if abs(frame["time"] - source_time) < KEYFRAME_EPSILON), None)
        if existing is None:
            channel["keyframes"].append({"id": str(uuid.uuid4()).upper(), "time": source_time, "value": value, "interpolation": curve})
        else:
            existing["value"], existing["interpolation"] = value, curve
        channel["keyframes"].sort(key=lambda frame: frame["time"])
        candidate.validate(); self._channels = candidate._channels

    def remove(self, prop: str, source_time: float) -> None:
        for channel in self._channels:
            if channel["property"] == prop:
                channel["keyframes"] = [frame for frame in channel["keyframes"] if abs(frame["time"] - source_time) >= KEYFRAME_EPSILON]
        self._channels = [channel for channel in self._channels if channel["keyframes"]]

    def clear(self, prop: str) -> None:
        self._channels = [channel for channel in self._channels if channel["property"] != prop]

    def expression(self, prop: str, source_clock: str, fallback: float) -> str:
        """The same five interpolation rules expressed for FFmpeg's frame clock."""
        frames = self.frames(prop)
        if not frames:
            return f"{fallback:.9f}"
        segments = []
        for previous in frames:
            following = next((frame for frame in frames if frame["time"] > previous["time"] + KEYFRAME_EPSILON), None)
            curve = previous["interpolation"]
            if following is None or curve == "hold":
                segment = f"{previous['value']:.9f}"
            else:
                start, end = previous["time"], following["time"]
                u = f"clip((({source_clock})-{start:.9f})/{end-start:.9f},0,1)"
                eased = u
                if curve == "easeIn": eased = f"pow({u},3)"
                elif curve == "easeOut": eased = f"1-pow(1-({u}),3)"
                elif curve == "easeInOut": eased = f"({u})*({u})*(3-2*({u}))"
                segment = f"{previous['value']:.9f}+({following['value']-previous['value']:.9f})*({eased})"
            segments.append(segment)
        # A balanced decision tree stays within FFmpeg's expression recursion
        # limit even for long channels; a 2,000-deep nested if does not.
        def decision(first, last):
            if first == last: return f"({segments[first]})"
            middle = (first+last)//2
            return f"if(gte(({source_clock})+{KEYFRAME_EPSILON:.9f},{frames[middle+1]['time']:.9f}),{decision(middle+1,last)},{decision(first,middle)})"
        return decision(0,len(frames)-1)
