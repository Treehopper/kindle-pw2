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
        precip, rh, code = h["precipitation"][i] or 0, h["relative_humidity_2m"][i], h["weather_code"][i]
        cold = min(temp, ground if ground is not None else temp) <= 0.5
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


def wrap(draw, text, fnt, width):
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if draw.textlength(trial, font=fnt) <= width:
            line = trial
        else:
            lines.append(line)
            line = word
    if line:
        lines.append(line)
    return lines


def fmt_time(iso):
    t = datetime.fromisoformat(iso).astimezone(TZ)
    return f"{TAGE_KURZ[t.weekday()]} {t:%H:%M}"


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
    cur = fc["current"]
    temp = f"{round(cur['temperature_2m'])}°"
    f_big = font(150, True)
    d.text((MARGIN - 6, y - 20), temp, font=f_big, fill=0)
    x2 = MARGIN + d.textlength(temp, font=f_big) + 24
    d.text((x2, y + 8), WMO.get(cur["weather_code"], "–"), font=font(38, True), fill=0)
    d.text((x2, y + 60), f"Gefühlt {round(cur['apparent_temperature'])}°", font=font(28), fill=40)
    d.text((x2, y + 96), f"Wind {round(cur['wind_speed_10m'])} km/h · Feuchte {cur['relative_humidity_2m']} %",
           font=font(24), fill=40)
    today = fc["daily"]
    d.text((x2, y + 130), f"Heute {round(today['temperature_2m_min'][0])}° / {round(today['temperature_2m_max'][0])}°",
           font=font(24), fill=40)
    y += 190

    # Ice / frost box
    ice_alerts = [a for a in (alerts or []) if is_ice_alert(a)]
    other_alerts = [a for a in (alerts or []) if not is_ice_alert(a)]
    level, reason = ice_estimate(fc, now)
    f_box_t, f_box = font(34, True), font(24)
    if ice_alerts or level == 2:
        lines = []
        for a in ice_alerts:
            lines.append((a.get("headline_de") or a.get("event_de") or "Warnung", True))
            lines.append((f"{fmt_time(a['onset'])} – {fmt_time(a['expires'])}", False))
            desc = (a.get("description_de") or "").split("\n")[0]
            if desc:
                lines.extend((l, False) for l in wrap(d, desc, f_box, inner - 40))
        if level == 2:
            lines.extend((l, False) for l in wrap(d, f"Eigene Einschätzung: {reason}", f_box, inner - 40))
        box_h = 70 + sum(34 if b else 30 for _, b in lines) + 10
        d.rectangle((MARGIN, y, W - MARGIN, y + box_h), fill=0)
        d.text((MARGIN + 20, y + 16), "⚠ GLÄTTE / FROST", font=f_box_t, fill=255)
        ty = y + 66
        for text, bold in lines:
            d.text((MARGIN + 20, ty), text, font=font(26, True) if bold else f_box, fill=255)
            ty += 34 if bold else 30
        y += box_h + 20
    else:
        box_h = 70 if level == 0 else 100
        d.rectangle((MARGIN, y, W - MARGIN, y + box_h), outline=0, width=3)
        title = "Keine Glättewarnung" if alerts is not None else "Warnungen nicht abrufbar"
        d.text((MARGIN + 20, y + 16), title, font=f_box_t, fill=0)
        if level == 1:
            d.text((MARGIN + 20, y + 60), wrap(d, f"Vorsicht: {reason}", f_box, inner - 40)[0], font=f_box, fill=0)
        y += box_h + 20

    for a in other_alerts[:2]:
        d.text((MARGIN, y), f"⚠ {a.get('headline_de') or a.get('event_de')}", font=font(24, True), fill=0)
        y += 30
        d.text((MARGIN + 28, y), f"{fmt_time(a['onset'])} – {fmt_time(a['expires'])}", font=font(22), fill=60)
        y += 36

    # Next hours
    y += 6
    d.text((MARGIN, y), "Nächste Stunden", font=font(26, True), fill=0)
    y += 40
    h = fc["hourly"]
    start = next(i for i, t in enumerate(h["time"]) if datetime.fromisoformat(t).replace(tzinfo=TZ) >= now.replace(minute=0, second=0, microsecond=0))
    cols = 8
    cw = inner / cols
    for c in range(cols):
        i = start + c * 2
        if i >= len(h["time"]):
            break
        cx = MARGIN + c * cw + cw / 2
        for text, fnt, fill, dy in [
            (datetime.fromisoformat(h["time"][i]).strftime("%H"), font(22), 60, 0),
            (f"{round(h['temperature_2m'][i])}°", font(30, True), 0, 28),
            (f"{h['precipitation_probability'][i] or 0} %", font(20), 60, 68),
        ]:
            d.text((cx - d.textlength(text, font=fnt) / 2, y + dy), text, font=fnt, fill=fill)
    y += 100
    d.line((MARGIN, y, W - MARGIN, y), fill=160, width=2)
    y += 16

    # Next days (one line each: day, condition + rain chance, min/max)
    days = fc["daily"]
    f_day, f_day_b, f_rain = font(26), font(26, True), font(22)
    for i in range(1, min(4, len(days["time"]))):
        if y > H - 120:
            break
        name = TAGE[datetime.fromisoformat(days["time"][i]).weekday()]
        d.text((MARGIN, y), name, font=f_day_b, fill=0)
        cond = WMO.get(days["weather_code"][i], "–")
        d.text((MARGIN + 195, y), cond, font=f_day, fill=0)
        rain = f"{days['precipitation_probability_max'][i] or 0} %"
        d.text((MARGIN + 195 + d.textlength(cond, font=f_day) + 12, y + 4), rain, font=f_rain, fill=90)
        temps = f"{round(days['temperature_2m_min'][i])}° / {round(days['temperature_2m_max'][i])}°"
        d.text((W - MARGIN - d.textlength(temps, font=f_day_b), y), temps, font=f_day_b, fill=0)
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
