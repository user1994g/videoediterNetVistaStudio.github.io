"""Shared Mac effect names, constrained numeric FFmpeg filters for preview and export."""
from .model import finite

EFFECTS = {
    "monochrome": ("Monochrome", "monochromeAmount", 100, 100),
    "sepia": ("Sepia", "sepiaAmount", 100, 100),
    "blur": ("Blur", "blurRadius", 500, 10),
    "sharpen": ("Sharpen", "sharpenAmount", 400, 100),
    "vignette": ("Vignette", "vignetteIntensity", 100, 100),
}
EXTRAS = {
    "exposure": ("Exposure (EV × 100)", -300, 300, 100),
    "tint": ("Tint", -100, 100, 1),
    "shadows": ("Lift shadows", 0, 100, 100),
    "highlights": ("Recover highlights", 0, 100, 100),
    "vibrance": ("Vibrance", -100, 100, 100),
    "hue": ("Hue (degrees)", -180, 180, 1),
}


def effect_order(clip):
    saved = clip.effects.get("effectOrder")
    order = [name for name in saved if isinstance(name, str) and name in EFFECTS] if isinstance(saved, list) else []
    return list(dict.fromkeys([*order, *EFFECTS]))


def key_colour(data):
    return tuple(round(255 * max(0, min(1, finite(data.get("key" + name), int(name == "Green")))))
                 for name in ("Red", "Green", "Blue"))


def key_filter(clip):
    data = clip.effects.get("ultraKey")
    if not isinstance(data, dict) or data.get("enabled") is not True:
        return None
    colour = "%02x%02x%02x" % key_colour(data)
    tolerance = .01 + .59 * max(0, min(1, finite(data.get("tolerance"), .5)))
    blend = .35 * max(0, min(1, finite(data.get("soften"))))
    return f"format=rgba,colorkey=0x{colour}:{tolerance:.4f}:{blend:.4f}"


def look_filters(clip):
    extras = clip.raw.get("colorExtras")
    extras = extras if isinstance(extras, dict) else {}
    values = {key: max(lo/unit, min(hi/unit, finite(extras.get(key))))
              for key, (_, lo, hi, unit) in EXTRAS.items()}
    if values["exposure"]:
        yield f"exposure=exposure={values['exposure']:.4f}"
    if values["hue"]:
        yield f"hue=h={values['hue']:.4f}"
    if values["vibrance"]:
        yield f"vibrance=intensity={values['vibrance']:.4f}"
    warmth = (max(2000, min(10000, finite(clip.temperature, 6500))) - 6500) / 15000
    if warmth or any(values[k] for k in ("tint", "shadows", "highlights")):
        balances = []
        for group, level in (("s", values["shadows"] * .28), ("m", 0), ("h", -values["highlights"] * .28)):
            for channel, bias in (("r", warmth), ("g", -values["tint"] * .002), ("b", -warmth)):
                balances.append(f"{channel}{group}={level+bias:.4f}")
        yield "colorbalance=" + ":".join(balances)
    for name in effect_order(clip):
        _, prop, maximum, unit = EFFECTS[name]
        amount = max(0, min(maximum/unit, finite(clip.effects.get(prop))))
        if not amount:
            continue
        if name == "blur":
            yield f"gblur=sigma={amount:.4f}"
        elif name == "sharpen":
            yield f"unsharp=5:5:{amount:.4f}:5:5:0"
        elif name == "monochrome":
            yield f"hue=s={1-amount:.4f}"
        elif name == "sepia":
            coefficients = (.393, .769, .189, .349, .686, .168, .272, .534, .131)
            table = zip(("rr", "rg", "rb", "gr", "gg", "gb", "br", "bg", "bb"), coefficients)
            yield "colorchannelmixer=" + ":".join(
                f"{k}={amount*v+(1-amount)*(k[0]==k[1]):.4f}" for k, v in table)
        elif name == "vignette":
            yield f"vignette=angle={amount*1.1:.4f}"
