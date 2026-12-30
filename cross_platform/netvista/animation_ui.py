"""Native Qt source-time keyframe controls shared by the motion/colour workflow."""
from __future__ import annotations

from PySide6.QtCore import QEvent, QPointF, Qt, Signal
from PySide6.QtGui import QColor, QPainter, QPen, QPolygonF
from PySide6.QtWidgets import (QCheckBox, QComboBox, QDoubleSpinBox, QGroupBox,
                               QHBoxLayout, QLabel, QPushButton, QSlider, QVBoxLayout, QWidget)

from .animation import CURVES, PROPERTIES
from .model import TimelineClip


class KeyframeLane(QWidget):
    seekRequested = Signal(float)

    def __init__(self):
        super().__init__()
        self.setMinimumHeight(94)
        self.setMinimumWidth(0)
        self.setAccessibleName("Animation keyframe lane")
        self.start, self.end, self.playhead = 0.0, 1.0, 0.0
        self.frames = []
        self.setCursor(Qt.CursorShape.CrossCursor)

    def context(self, frames, start, duration, source_time):
        self.frames, self.start, self.end, self.playhead = frames, start, start + max(1/30, duration), source_time
        self.update()

    def x(self, source):
        return 8 + (source - self.start) / (self.end - self.start) * max(1, self.width() - 16)

    def paintEvent(self, _event):
        painter = QPainter(self); painter.fillRect(self.rect(), QColor("#15191f"))
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(QColor("#697381"))
        for index in range(5):
            source = self.start + (self.end-self.start) * index / 4
            x = self.x(source); painter.drawLine(QPointF(x, 22), QPointF(x, self.height()))
            painter.drawText(int(max(0, min(self.width()-40, x-16))), 16, f"{source-self.start:.2f}")
        painter.setPen(QColor("#4c5664")); painter.drawLine(8, 62, self.width()-8, 62)
        for frame in self.frames:
            if self.start - 1e-8 <= frame["time"] <= self.end + 1e-8:
                x = self.x(frame["time"])
                painter.setPen(QColor("#e6d7ff")); painter.setBrush(QColor("#bc85ea"))
                painter.drawPolygon(QPolygonF([QPointF(x,55),QPointF(x+7,62),QPointF(x,69),QPointF(x-7,62)]))
        painter.setPen(QPen(QColor("#f05b5e"), 1.5))
        x = self.x(self.playhead); painter.drawLine(QPointF(x,23),QPointF(x,self.height()))
        painter.setBrush(QColor("#f05b5e")); painter.drawPolygon(QPolygonF([QPointF(x-5,23),QPointF(x+5,23),QPointF(x,30)]))

    def mousePressEvent(self, event):
        if event.button() != Qt.MouseButton.LeftButton or not self.isEnabled(): return
        point = event.position(); source = self.start + (point.x()-8) / max(1,self.width()-16) * (self.end-self.start)
        if abs(point.y()-62) <= 14:
            hits = [frame for frame in self.frames if abs(self.x(frame["time"])-point.x()) <= 9]
            if hits: source = min(hits,key=lambda frame:abs(self.x(frame["time"])-point.x()))["time"]
        self.seekRequested.emit(max(self.start,min(self.end,source)))


class AnimationPanel(QGroupBox):
    editStarted = Signal()
    editFinished = Signal()
    valueEdited = Signal(float)
    addRequested = Signal()
    removeRequested = Signal()
    clearRequested = Signal()
    curveEdited = Signal(str)
    seekRequested = Signal(float)

    def __init__(self):
        super().__init__("Animation")
        self.clip_id = None
        self._binding = 0
        self._gesture_binding = None
        self._numeric_binding = None
        self.edit_target = None
        layout = QVBoxLayout(self); layout.setContentsMargins(8,10,8,8)
        self.property = QComboBox(); self.property.setAccessibleName("Animation property")
        for prop,(title,*_rest) in PROPERTIES.items(): self.property.addItem(title,prop)
        self.curve = QComboBox(); self.curve.setAccessibleName("Keyframe interpolation")
        for curve,title in CURVES.items(): self.curve.addItem(title,curve)
        self.curve.setCurrentIndex(self.curve.findData("linear"))
        layout.addWidget(self.property); layout.addWidget(self.curve)
        self.time = QDoubleSpinBox(); self.time.setDecimals(3); self.time.setRange(0,1e9); self.time.setSuffix(" s"); self.time.setAccessibleName("Clip animation time")
        layout.addWidget(self.time)
        row = QHBoxLayout(); self.slider = QSlider(Qt.Orientation.Horizontal); self.slider.setRange(0,1000); self.slider.setAccessibleName("Animated property value")
        self.value = QDoubleSpinBox(); self.value.setDecimals(3); self.value.setMaximumWidth(84); self.value.setAccessibleName("Animated numeric value")
        self.value.installEventFilter(self)
        row.addWidget(self.slider,1); row.addWidget(self.value); layout.addLayout(row)
        self.auto = QCheckBox("Auto keyframe"); layout.addWidget(self.auto)
        self.lane = KeyframeLane(); layout.addWidget(self.lane)
        self.summary = QLabel("Select a video clip."); self.summary.setWordWrap(True); layout.addWidget(self.summary)
        row = QHBoxLayout(); self.previous = QPushButton("◀"); self.add = QPushButton("◆ Add / update"); self.next = QPushButton("▶")
        self.previous.setAccessibleName("Previous keyframe"); self.next.setAccessibleName("Next keyframe"); self.add.setAccessibleName("Add or update keyframe")
        for button in (self.previous,self.add,self.next): row.addWidget(button)
        layout.addLayout(row)
        row = QHBoxLayout(); self.remove = QPushButton("Remove here"); self.clear = QPushButton("Clear property")
        row.addWidget(self.remove); row.addWidget(self.clear); layout.addLayout(row)
        self.property.currentIndexChanged.connect(self.property_changed)
        self.curve.currentIndexChanged.connect(lambda _index:self.curveEdited.emit(self.curve.currentData()))
        self.slider.sliderPressed.connect(self.begin_edit); self.slider.sliderReleased.connect(self.finish_edit)
        self.slider.valueChanged.connect(self.slider_changed); self.value.editingFinished.connect(self.numeric_changed)
        self.add.clicked.connect(self.addRequested); self.remove.clicked.connect(self.removeRequested); self.clear.clicked.connect(self.clearRequested)
        self.lane.seekRequested.connect(self.seekRequested); self.time.editingFinished.connect(lambda:self.seekRequested.emit(self.lane.start+self.time.value()))
        self.previous.clicked.connect(lambda:self.navigate(-1)); self.next.clicked.connect(lambda:self.navigate(1))
        self.property_changed()

    def property_changed(self, _index=0):
        self._binding += 1
        self.finish_edit()
        prop = self.property.currentData(); minimum,maximum = PROPERTIES[prop][1:3]
        self.value.setRange(minimum,maximum)
        self.context(self._clip if hasattr(self,"_clip") else None,self._duration if hasattr(self,"_duration") else 1,self.lane.playhead)

    def context(self, clip: TimelineClip | None, duration: float, source_time: float):
        if clip is None or clip.id != self.clip_id:
            self._binding += 1; self._gesture_binding = None; self.edit_target = None
        self.clip_id = clip.id if clip else None; self._clip, self._duration = clip, duration
        self.setEnabled(clip is not None and clip.kind == "video")
        prop = self.property.currentData(); frames = clip.animation.frames(prop) if clip else []
        self.lane.context(frames,clip.in_point if clip else 0,duration,source_time)
        self.time.blockSignals(True); self.time.setRange(0,duration); self.time.setValue(max(0,source_time-(clip.in_point if clip else 0))); self.time.blockSignals(False)
        if clip:
            evaluated = clip.value(prop,source_time)
            if not self.slider.isSliderDown() and not self.value.hasFocus():
                self.value.blockSignals(True); self.value.setValue(evaluated); self.value.blockSignals(False)
                minimum,maximum = PROPERTIES[prop][1:3]
                self.slider.blockSignals(True); self.slider.setValue(round((evaluated-minimum)/(maximum-minimum)*1000)); self.slider.blockSignals(False)
            here = next((frame for frame in frames if abs(frame["time"]-source_time)<1/60),None)
            if here:
                self.curve.blockSignals(True); self.curve.setCurrentIndex(self.curve.findData(here["interpolation"])); self.curve.blockSignals(False)
        self.summary.setText(f"{len(frames)} keyframes · diamonds seek the source picture." if frames else "Move the playhead, set a value, then add a diamond.")

    def begin_edit(self):
        self.edit_target = (self.clip_id,self.property.currentData(),self.lane.playhead)
        self._gesture_binding = self._binding; self.editStarted.emit()

    def finish_edit(self):
        if self._gesture_binding is not None: self.editFinished.emit()
        self._gesture_binding = None; self.edit_target = None

    def slider_changed(self, value):
        if self.slider.isSliderDown() and self._gesture_binding != self._binding: return
        minimum,maximum = PROPERTIES[self.property.currentData()][1:3]
        evaluated = minimum + value/1000*(maximum-minimum)
        self.value.blockSignals(True); self.value.setValue(evaluated); self.value.blockSignals(False)
        self.valueEdited.emit(evaluated)

    def numeric_changed(self):
        if self._numeric_binding is not None and self._numeric_binding != self._binding: return
        self.valueEdited.emit(self.value.value())
        self.edit_target = None

    def eventFilter(self, watched, event):
        if watched is self.value and event.type() == QEvent.Type.FocusIn:
            self._numeric_binding = self._binding
            self.edit_target = (self.clip_id,self.property.currentData(),self.lane.playhead)
        return super().eventFilter(watched,event)

    def navigate(self, direction):
        frames = self.lane.frames
        eligible = [frame["time"] for frame in frames if (frame["time"]-self.lane.playhead)*direction > 1/60 and self.lane.start <= frame["time"] <= self.lane.end]
        if eligible: self.seekRequested.emit(min(eligible) if direction>0 else max(eligible))
