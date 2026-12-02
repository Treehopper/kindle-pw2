#!/usr/bin/env python3
"""Render a weather screensaver for the Kindle Paperwhite 2 (758x1024, 8-bit grayscale PNG).

Data:
  - Forecast: Open-Meteo (https://open-meteo.com), no API key
  - Official warnings incl. frost/ice: Deutscher Wetterdienst via Bright Sky (https://brightsky.dev)

Usage: python render.py [output.png]
"""
import json
import os
import sys
import urllib.parse
import urllib.request
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from PIL import Image, ImageDraw, ImageFont

PLACE = os.environ.get("WEATHER_PLACE", "Haar")
LAT = float(os.environ.get("WEATHER_LAT", "48.1086"))
LON = float(os.environ.get("WEATHER_LON", "11.7317"))
TZ = ZoneInfo("Europe/Berlin")
W, H = 758, 1024
MARGIN = 36

# DWD warnings that mean slippery roads or frost (matched against event_en / event_de)
ICE_WORDS = ("ice", "icy", "glaze", "frost", "glätte", "glatteis", "reif")

WMO = {
    0: "Klar", 1: "Überwiegend klar", 2: "Teils bewölkt", 3: "Bedeckt",
    45: "Nebel", 48: "Gefrierender Nebel",
    51: "Leichter Niesel", 53: "Nieselregen", 55: "Starker Niesel",
    56: "Gefrierender Niesel", 57: "Gefrierender Niesel",
    61: "Leichter Regen", 63: "Regen", 65: "Starker Regen",
    66: "Gefrierender Regen", 67: "Gefrierender Regen",
    71: "Leichter Schnee", 73: "Schneefall", 75: "Starker Schnee", 77: "Schneegriesel",
    80: "Regenschauer", 81: "Regenschauer", 82: "Starke Schauer",
    85: "Schneeschauer", 86: "Schneeschauer",
    95: "Gewitter", 96: "Gewitter, Hagel", 99: "Gewitter, Hagel",
}
TAGE = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]
TAGE_KURZ = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
MONATE = ["Jan", "Feb", "März", "Apr", "Mai", "Juni", "Juli", "Aug", "Sep", "Okt", "Nov", "Dez"]
FREEZING_CODES = {48, 56, 57, 66, 67}


def get_json(url, params):
    full = url + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(full, headers={"User-Agent": "kindle-weather-screensaver"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def fetch():
    forecast = get_json("https://api.open-meteo.com/v1/forecast", {
        "latitude": LAT, "longitude": LON, "timezone": "Europe/Berlin", "forecast_days": 4,
        "current": "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,relative_humidity_2m",
        "hourly": "temperature_2m,precipitation_probability,precipitation,weather_code,"
                  "relative_humidity_2m,soil_temperature_0cm",
        "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,"
                 "precipitation_probability_max,sunrise,sunset",
    })
    try:
        alerts = get_json("https://api.brightsky.dev/alerts", {"lat": LAT, "lon": LON}).get("alerts", [])
    except Exception as e:  # keep rendering the forecast if the warning service is down
        print(f"warning: alerts unavailable: {e}", file=sys.stderr)
        alerts = None
    return forecast, alerts


def is_ice_alert(a):
    text = f"{a.get('event_en', '')} {a.get('event_de', '')}".lower()
    return any(w in text for w in ICE_WORDS)


def ice_estimate(fc, now):
    """Own rough slippery-road estimate for the next 24 h (not an official warning)."""
    h = fc["hourly"]
    times = [datetime.fromisoformat(t).replace(tzinfo=TZ) for t in h["time"]]
    level, reason = 0, ""
    recent_wet = False
    for i, t in enumerate(times):
        if t < now - timedelta(hours=12) or t > now + timedelta(hours=24):
            continue
        temp, ground = h["temperature_2m"][i], h["soil_temperature_0cm"][i]
        precip, rh, code = h["precipitation"][i] or 0, h["relative_humidity_2m"][i] or 0, h["weather_code"][i]
        known = [v for v in (temp, ground) if v is not None]
        if not known:
            continue  # no data for this hour
        cold = min(known) <= 0.5
        if t < now:
            recent_wet = recent_wet or precip > 0.1
            continue
        when = t.strftime("%H:%M")
        if code in FREEZING_CODES:
            return 2, f"{WMO[code]} gegen {when} Uhr erwartet"
        if cold and precip > 0.1:
            return 2, f"Niederschlag auf gefrorenem Boden gegen {when} Uhr"
        if cold and (recent_wet or rh >= 92) and level < 1:
            level, reason = 1, f"Boden um 0 °C und feucht ab {when} Uhr"
    return level, reason


def font(size, bold=False):
    names = ["DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf"]
    dirs = [os.path.join(os.path.dirname(__file__), "fonts"),
            "/usr/share/fonts/truetype/dejavu", "/Library/Fonts", os.path.expanduser("~/Library/Fonts")]
    for d in dirs:
        for n in names:
            p = os.path.join(d, n)
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
    for p in ["/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else
              "/System/Library/Fonts/Supplemental/Arial.ttf"]:
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    return ImageFont.load_default(size)


# --- None-safe formatting (a missing value shows "–" instead of crashing the whole render) ---
def deg(v):
    return "–" if v is None else f"{round(v)}°"


def pct(v):
    return f"{0 if v is None else round(v)} %"


def ival(v):
    return "–" if v is None else str(round(v))


def fit(draw, text, size, bold, width, min_size=None):
    """Font that makes text fit into width (shrinking down to min_size), and the text, cut with … if needed."""
    min_size = min_size or max(12, int(size * 0.7))
    for s in range(size, min_size - 1, -1):
        f = font(s, bold)
        if draw.textlength(text, font=f) <= width:
            return f, text
    f = font(min_size, bold)
    while text and draw.textlength(text + "…", font=f) > width:
        text = text[:-1]
    return f, text.rstrip() + "…"


def wrap(draw, text, fnt, width):
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if draw.textlength(trial, font=fnt) <= width or not line:
            line = trial
        else:
            lines.append(line)
            line = word
    if line:
        lines.append(line)
    return lines


def fmt_time(iso):
    if not iso:
        return None
    t = datetime.fromisoformat(iso).astimezone(TZ)
    return f"{TAGE_KURZ[t.weekday()]} {t:%H:%M}"


def period(a):
    start, end = fmt_time(a.get("onset")), fmt_time(a.get("expires"))
    if start and end:
        return f"{start} – {end}"
    if start:
        return f"ab {start}, bis auf Weiteres"
    return f"bis {end}" if end else "bis auf Weiteres"


# vertical space the hourly + daily forecast and the footer need at the bottom of the screen
BOTTOM_RESERVED = 46 + 100 + 16 + 3 * 44 + 80


def render(fc, alerts, out):
    now = datetime.now(TZ)
    img = Image.new("L", (W, H), 255)
    d = ImageDraw.Draw(img)
    inner = W - 2 * MARGIN
    y = MARGIN

    # Header
    d.text((MARGIN, y), PLACE, font=font(40, True), fill=0)
    stamp = f"Stand {TAGE_KURZ[now.weekday()]} {now.day}. {MONATE[now.month - 1]}, {now:%H:%M}"
    f_small = font(22)
    d.text((W - MARGIN - d.textlength(stamp, font=f_small), y + 14), stamp, font=f_small, fill=80)
    y += 60
    d.line((MARGIN, y, W - MARGIN, y), fill=0, width=3)
    y += 20

    # Current conditions
    cur = fc.get("current") or {}
    temp = deg(cur.get("temperature_2m"))
    f_big = font(150, True)
    d.text((MARGIN - 6, y - 20), temp, font=f_big, fill=0)
    x2 = MARGIN + d.textlength(temp, font=f_big) + 24
    right = W - MARGIN - x2
    for text, size, bold, fill, dy in [
        (WMO.get(cur.get("weather_code"), "–"), 38, True, 0, 8),
        (f"Gefühlt {deg(cur.get('apparent_temperature'))}", 28, False, 40, 60),
        (f"Wind {ival(cur.get('wind_speed_10m'))} km/h · Feuchte {pct(cur.get('relative_humidity_2m'))}", 24, False, 40, 96),
        (f"Heute {deg((fc['daily'].get('temperature_2m_min') or [None])[0])} / "
         f"{deg((fc['daily'].get('temperature_2m_max') or [None])[0])}", 24, False, 40, 130),
    ]:
        f, t = fit(d, text, size, bold, right)
        d.text((x2, y + dy), t, font=f, fill=fill)
    y += 190

    # Ice / frost box. Its height is capped so the forecast below always stays on screen.
    max_bottom = H - BOTTOM_RESERVED
    ice_alerts = [a for a in (alerts or []) if is_ice_alert(a)]
    other_alerts = [a for a in (alerts or []) if not is_ice_alert(a)]
    level, reason = ice_estimate(fc, now)
    f_box_t, f_box, f_box_b = font(34, True), font(24), font(26, True)
    text_w = inner - 40
    if ice_alerts or level == 2:
        lines = []
        for a in ice_alerts:
            try:
                f, head = fit(d, a.get("headline_de") or a.get("event_de") or "Warnung", 26, True, text_w)
                lines.append((head, True))
                lines.append((period(a), False))
                desc = (a.get("description_de") or "").split("\n")[0]
                if desc:
                    lines.extend((l, False) for l in wrap(d, desc, f_box, text_w)[:2])
            except Exception as e:  # one odd warning must not break the whole image
                print(f"warning: skipped alert: {e}", file=sys.stderr)
        if level == 2:
            lines.extend((l, False) for l in wrap(d, f"Eigene Einschätzung: {reason}", f_box, text_w)[:2])
        # drop lines that don't fit, and say so
        avail = max_bottom - y - 20 - 76
        used, kept = 0, []
        for text, bold in lines:
            hgt = 34 if bold else 30
            if used + hgt > avail - 30:
                kept.append(("… weitere Hinweise gekürzt", False))
                used += 30
                break
            kept.append((text, bold))
            used += hgt
        box_h = 76 + used
        d.rectangle((MARGIN, y, W - MARGIN, y + box_h), fill=0)
        d.text((MARGIN + 20, y + 16), "⚠ GLÄTTE / FROST", font=f_box_t, fill=255)
        ty = y + 66
        for text, bold in kept:
            fnt, t = fit(d, text, 26 if bold else 24, bold, text_w)
            d.text((MARGIN + 20, ty), t, font=fnt, fill=255)
            ty += 34 if bold else 30
        y += box_h + 20
    else:
        box_h = 70 if level == 0 else 100
        d.rectangle((MARGIN, y, W - MARGIN, y + box_h), outline=0, width=3)
        title = "Keine Glättewarnung" if alerts is not None else "Warnungen nicht abrufbar"
        d.text((MARGIN + 20, y + 16), title, font=f_box_t, fill=0)
        if level == 1:
            f, t = fit(d, f"Vorsicht: {reason}", 24, False, text_w)
            d.text((MARGIN + 20, y + 60), t, font=f, fill=0)
        y += box_h + 20

    # other warnings (storm, rain, ...), only as many as fit
    for a in other_alerts:
        if y + 66 > max_bottom:
            break
        try:
            f, t = fit(d, f"⚠ {a.get('headline_de') or a.get('event_de') or 'Warnung'}", 24, True, inner)
            d.text((MARGIN, y), t, font=f, fill=0)
            f, t = fit(d, period(a), 22, False, inner - 28)
            d.text((MARGIN + 28, y + 30), t, font=f, fill=60)
            y += 66
        except Exception as e:
            print(f"warning: skipped alert: {e}", file=sys.stderr)

    # Next hours (always starts by max_bottom, so it can't be pushed off screen)
    y = min(y, max_bottom) + 6
    d.text((MARGIN, y), "Nächste Stunden", font=font(26, True), fill=0)
    y += 40
    h = fc["hourly"]
    hour_now = now.replace(minute=0, second=0, microsecond=0)
    start = next((i for i, t in enumerate(h["time"]) if datetime.fromisoformat(t).replace(tzinfo=TZ) >= hour_now), 0)
    cols = 8
    cw = inner / cols
    for c in range(cols):
        i = start + c * 2
        if i >= len(h["time"]):
            break
        cx = MARGIN + c * cw + cw / 2
        for text, fnt, fill, dy in [
            (datetime.fromisoformat(h["time"][i]).strftime("%H"), font(22), 60, 0),
            (deg(h["temperature_2m"][i]), font(30, True), 0, 28),
            (pct(h["precipitation_probability"][i]), font(20), 60, 68),
        ]:
            d.text((cx - d.textlength(text, font=fnt) / 2, y + dy), text, font=fnt, fill=fill)
    y += 100
    d.line((MARGIN, y, W - MARGIN, y), fill=160, width=2)
    y += 16

    # Next days (one line each: day, condition + rain chance, min/max)
    days = fc["daily"]
    f_day_b, f_rain = font(26, True), font(22)
    for i in range(1, min(4, len(days["time"]))):
        if y > H - 120:
            break
        name = TAGE[datetime.fromisoformat(days["time"][i]).weekday()]
        d.text((MARGIN, y), name, font=f_day_b, fill=0)
        temps = f"{deg(days['temperature_2m_min'][i])} / {deg(days['temperature_2m_max'][i])}"
        tw = d.textlength(temps, font=f_day_b)
        d.text((W - MARGIN - tw, y), temps, font=f_day_b, fill=0)
        rain = pct(days["precipitation_probability_max"][i])
        rw = d.textlength(rain, font=f_rain)
        cond_w = (W - MARGIN - tw - 16) - (MARGIN + 195) - rw - 12
        f, cond = fit(d, WMO.get(days["weather_code"][i], "–"), 26, False, cond_w)
        d.text((MARGIN + 195, y), cond, font=f, fill=0)
        d.text((MARGIN + 195 + d.textlength(cond, font=f) + 12, y + 4), rain, font=f_rain, fill=90)
        y += 44

    # Footer
    # (the bottom ~40 px stay free for the Kindle's own "Abgerufen … · Akku …" line)
    foot = "Vorhersage: Open-Meteo · Warnungen: DWD über Bright Sky"
    f_foot = font(18)
    d.text((W / 2 - d.textlength(foot, font=f_foot) / 2, H - 70), foot, font=f_foot, fill=110)

    img.save(out, optimize=True)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "weather.png"
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    fc, alerts = fetch()
    render(fc, alerts, out)
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
