"""
Condenses hourly forecast data (~190 rows) into 7 daily rows.

Input: the polled response of either source, told apart by its shape:
  Bright Sky (DWD)  {weather: [...], sources: [...]}
  Open-Meteo        {hourly: {time: [...], ...}, current: {...}, utc_offset_seconds: ...}
With the optional UV index, TRMNL wraps several polling URLs as {IDX_0: forecast, IDX_1: Open-Meteo UV}; a
single URL arrives unwrapped. UV is read from any response with {daily: {time: [...], uv_index_max: [...]}}.
Output: the same for both. Language- and unit-neutral data (°C, unrounded; weekday as 0 = Monday);
the views translate labels and convert units. A day without any rain data has rain: None.
When the polled source fails (e.g. Open-Meteo's 429 when too many TRMNL devices ask, or Bright Sky's 404 when no
DWD station is near), the transform asks MET Norway itself (source "met-norway"). MET Norway limits each app, not
each IP address, so it still answers TRMNL's shared servers; outside the Nordics it has no chance of rain (rain: None).
If MET Norway fails too, the last forecast is shown again while it is under 12 hours old.
No forecast at all: no days, and source names the source the polling URL asked, from the settings, so the views can
say who is not answering; reason "no-station" when Bright Sky has no station near the location.
"""
import json
from collections import Counter
from datetime import datetime, timedelta, timezone
from urllib.request import Request, urlopen

try:
    from zoneinfo import ZoneInfo
except ImportError:
    ZoneInfo = None

DAYS = 7
# MET Norway's terms: name the app in the User-Agent, at most 4 decimals in the coordinates.
MET_URL = "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=%.4f&lon=%.4f"
MET_AGENT = "trmnl-weather-curve/1.0 github.com/samumatic/trmnl-weather-curve"
# TRMNL stops a transform after 5 seconds.
MET_TIMEOUT = 3
# The last forecast is shown again for this long after its update time.
LAST_GOOD_FOR = timedelta(hours=12)
# Daytime hours used to pick a day's icon.
DAY_HOURS = range(7, 20)
# WMO weather code (Open-Meteo) -> Bright Sky icon name.
WMO_ICONS = {
    0: "clear", 1: "clear", 2: "partly-cloudy", 3: "cloudy",
    45: "fog", 48: "fog",
    51: "rain", 53: "rain", 55: "rain", 56: "sleet", 57: "sleet",
    61: "rain", 63: "rain", 65: "rain", 66: "sleet", 67: "sleet",
    71: "snow", 73: "snow", 75: "snow", 77: "snow",
    80: "rain", 81: "rain", 82: "rain", 85: "snow", 86: "snow",
    95: "thunderstorm", 96: "thunderstorm", 99: "thunderstorm",
}
# Icons that win over the most common one when they occur for 2+ daytime hours.
SEVERE = ["thunderstorm", "hail", "snow", "sleet"]


def met_icon(symbol, is_day):
    """MET Norway symbol code (e.g. "lightrainshowers_day") -> Bright Sky icon name."""
    base = (symbol or "").split("_")[0]
    for part, icon in (("thunder", "thunderstorm"), ("sleet", "sleet"), ("snow", "snow"), ("rain", "rain"),
                       ("fog", "fog"), ("clearsky", "clear"), ("fair", "clear"), ("partlycloudy", "partly-cloudy")):
        if part in base:
            return icon + ("-day" if is_day else "-night") if icon in ("clear", "partly-cloudy") else icon
    return "cloudy"


def day_icon(hours):
    icons = [(w.get("icon") or "").replace("-night", "-day") for w in hours]
    icons = [i for i in icons if i]
    if not icons:
        return "cloudy"
    counts = Counter(icons)
    for icon in SEVERE:
        if counts[icon] >= 2:
            return icon
    if counts["rain"] >= 4:
        return "rain"
    base = counts.most_common(1)[0][0]
    wet = sum(1 for w in hours if (w.get("precipitation") or 0) >= 0.1)
    if wet >= 2:
        return "partly-cloudy-rain" if base in ("partly-cloudy-day", "clear-day") else "rain"
    return base


def rnd1(value):
    return None if value is None else round(value, 1)


def wmo_icon(code, is_day):
    icon = WMO_ICONS.get(code, "cloudy")
    return icon + ("-day" if is_day else "-night") if icon in ("clear", "partly-cloudy") else icon


def rows_brightsky(input):
    rows = []
    for w in input.get("weather", []):
        if not w.get("timestamp"):
            continue
        rows.append({
            "_t": datetime.fromisoformat(w["timestamp"]),
            "timestamp": w["timestamp"],
            "temperature": w.get("temperature"),
            "icon": w.get("icon"),
            "precipitation": w.get("precipitation"),
            "probs": [w[k] for k in ("precipitation_probability", "precipitation_probability_6h") if w.get(k) is not None],
        })
    # The hourly record closest to now.
    now_utc = datetime.now(timezone.utc)
    current = min(rows, key=lambda r: abs(r["_t"] - now_utc)) if rows else None
    forecast = next((s for s in input.get("sources", []) if s.get("observation_type") == "forecast"), {})
    station = (forecast.get("station_name") or "").title()
    now = {"temp": rnd1(current["temperature"]), "icon": current["icon"] or "cloudy", "t": current["_t"],
           "updated": current["timestamp"]} if current else None
    return rows, now, station


def rows_open_meteo(input):
    h = input.get("hourly") or {}
    times = h.get("time") or []

    def col(name, i):
        values = h.get(name) or []
        return values[i] if i < len(values) else None

    rows = []
    for i, ts in enumerate(times):
        prob = col("precipitation_probability", i)
        rows.append({
            "_t": datetime.fromisoformat(ts),
            "timestamp": ts,
            "temperature": col("temperature_2m", i),
            "icon": wmo_icon(col("weather_code", i), col("is_day", i) != 0),
            "precipitation": col("precipitation", i),
            "probs": [] if prob is None else [prob],
        })

    # Local time without offset ("2026-10-19T11:15"); the offset comes from the response.
    cur = input.get("current") or {}
    offset = int(input.get("utc_offset_seconds") or 0)
    sign = "+" if offset >= 0 else "-"
    zone = "%s%02d:%02d" % (sign, abs(offset) // 3600, abs(offset) // 60 % 60)
    now = None
    if cur.get("time"):
        t = datetime.fromisoformat(cur["time"])
        icon = wmo_icon(cur.get("weather_code"), cur.get("is_day") != 0)
        # Same shape as Bright Sky's "updated": the current hour, local time with offset.
        now = {"temp": rnd1(cur.get("temperature_2m")), "icon": icon, "t": t,
               "updated": t.strftime("%Y-%m-%dT%H:00:00") + zone}
    elif rows:
        r = rows[0]
        now = {"temp": rnd1(r["temperature"]), "icon": r["icon"], "t": r["_t"], "updated": r["timestamp"] + ":00" + zone}
    return rows, now, ""


def uv_by_date(*responses):
    """Daily UV index maximum by ISO date, rounded to an integer. Empty when a response has none."""
    uv = {}
    for r in responses:
        d = r.get("daily") if isinstance(r, dict) else None
        if not isinstance(d, dict):
            continue
        for ts, value in zip(d.get("time") or [], d.get("uv_index_max") or []):
            if isinstance(value, (int, float)):
                uv[str(ts)[:10]] = int(value + 0.5)
    return uv


def settings(input):
    fields = ((input.get("trmnl") or {}).get("plugin_settings") or {}).get("custom_fields_values")
    return fields if isinstance(fields, dict) else {}


def location(input):
    """(lat, lon) from the settings, or None."""
    try:
        lat, lon = (float(v) for v in str(settings(input).get("lat_lon") or "").split(","))
    except ValueError:
        return None
    return lat, lon


def user_zone(input):
    """The user's time zone; its current UTC offset where the zone database is missing."""
    user = (input.get("trmnl") or {}).get("user") or {}
    try:
        return ZoneInfo(user["time_zone_iana"])
    except Exception:
        return timezone(timedelta(seconds=int(user.get("utc_offset") or 0)))


def asked_source(input):
    """The source the polling URL asks, by the same rule; "" when the settings are not in the input."""
    fields = settings(input)
    if not fields:
        return ""
    source = str(fields.get("data_source") or "auto").lower()
    if source in ("dwd", "open-meteo"):
        return source
    loc = location(input)
    if not loc:
        return ""
    lat, lon = loc
    return "dwd" if 34 <= lat <= 72 and -11 <= lon <= 26 else "open-meteo"


def fetch_met(input):
    """MET Norway's forecast for the location, or None."""
    loc = location(input)
    if not loc:
        return None
    try:
        request = Request(MET_URL % loc, headers={"User-Agent": MET_AGENT})
        with urlopen(request, timeout=MET_TIMEOUT) as response:
            return json.load(response)
    except Exception:
        return None


def rows_met(input, zone):
    """Hourly rows from MET Norway: hourly for ~2.5 days, then one record per 6 hours, spread over its hours with
    the period's highest and lowest temperature on its first row."""
    series = []
    for e in ((input.get("properties") or {}).get("timeseries") or []):
        try:
            series.append((datetime.fromisoformat(e["time"].replace("Z", "+00:00")), e.get("data") or {}))
        except (KeyError, TypeError, ValueError):
            continue
    rows = []
    for i, (t, d) in enumerate(series):
        period = d.get("next_1_hours") or d.get("next_6_hours")
        if not period:
            continue
        hours = 1 if d.get("next_1_hours") else 6
        if i + 1 < len(series):
            hours = max(1, min(hours, int((series[i + 1][0] - t).total_seconds() // 3600)))
        temp = ((d.get("instant") or {}).get("details") or {}).get("air_temperature")
        details = period.get("details") or {}
        temps = [temp]
        if hours > 1:
            six = (d.get("next_6_hours") or {}).get("details") or {}
            temps += [six.get("air_temperature_max"), six.get("air_temperature_min")]
        amount = details.get("precipitation_amount")
        prob = details.get("probability_of_precipitation")
        symbol = (period.get("summary") or {}).get("symbol_code")
        for h in range(hours):
            local = (t + timedelta(hours=h)).astimezone(zone)
            rows.append({
                "_t": local,
                "timestamp": local.isoformat(),
                "temperature": temp if h == 0 else None,
                "temps": temps if h == 0 else [],
                "icon": met_icon(symbol, "_night" not in (symbol or "")),
                "precipitation": None if amount is None else amount / hours,
                "probs": [] if prob is None else [prob],
            })
    now_utc = datetime.now(timezone.utc)
    timed = [r for r in rows if r["temperature"] is not None]
    current = min(timed, key=lambda r: abs(r["_t"] - now_utc)) if timed else None
    now = {"temp": rnd1(current["temperature"]), "icon": current["icon"], "t": current["_t"],
           "updated": current["_t"].replace(minute=0, second=0, microsecond=0).isoformat()} if current else None
    return rows, now, ""


def last_good(input, zone):
    """The last forecast without its past days, while it is under LAST_GOOD_FOR old and today and tomorrow remain."""
    prev = (input.get("trmnl") or {}).get("previous_merge_variables") or {}
    try:
        updated = datetime.fromisoformat(prev["updated"])
        if updated.tzinfo is None or datetime.now(timezone.utc) - updated > LAST_GOOD_FOR:
            return None
    except (KeyError, TypeError, ValueError):
        return None
    today = datetime.now(timezone.utc).astimezone(zone).date().isoformat()
    days = [d for d in prev.get("days") or [] if isinstance(d, dict) and str(d.get("date")) >= today]
    if len(days) < 2:
        return None
    return {"days": days, "now": prev.get("now") or {"temp": None, "icon": "cloudy"}, "station": prev.get("station") or "",
            "source": prev.get("source") or "", "updated": prev["updated"]}


def no_station(response):
    """Bright Sky's answer when no DWD station is within reach of the location."""
    return isinstance(response, dict) and "no sources" in str(response.get("detail") or "").lower()


def run(input):
    raw = input
    uv = {}
    if "IDX_0" in input:
        uv = uv_by_date(*(input[k] for k in sorted(input) if k.startswith("IDX_")))
        input = input["IDX_0"] if isinstance(input["IDX_0"], dict) else {}
    else:
        uv = uv_by_date(input)
    if isinstance(input.get("hourly"), dict):
        source = "open-meteo"
        rows, now, station = rows_open_meteo(input)
    else:
        source = "dwd"
        rows, now, station = rows_brightsky(input)
    reason = ""
    if not rows:
        zone = user_zone(raw)
        met = fetch_met(raw)
        rows, now, station = rows_met(met, zone) if isinstance(met, dict) else ([], None, "")
        if rows:
            source = "met-norway"
        else:
            kept = last_good(raw, zone)
            if kept:
                return kept
            source = asked_source(raw)
            if source == "dwd" and no_station(input):
                reason = "no-station"

    by_date = {}
    for w in rows:
        by_date.setdefault(w["_t"].date(), []).append(w)

    # Full days only (skips the trailing partial day), and today however much of it is left (MET Norway starts at the
    # current hour). Start at local today when a week follows it; otherwise (canned test data that has aged) start at
    # the data's first day.
    today = now["t"].date() if now else None
    full = sorted(d for d in by_date if len(by_date[d]) >= 12 or d == today)
    ahead = [d for d in full if today and d >= today]
    dates = ahead if len(ahead) >= DAYS else full

    days = []
    for d in dates:
        ws = by_date[d]
        temps = [t for w in ws for t in w.get("temps", [w.get("temperature")]) if t is not None]
        probs = [p for w in ws for p in w["probs"]]
        days.append({
            "date": d.isoformat(),
            "weekday": d.weekday(),
            "day": d.day,
            "month": d.month,
            "high": rnd1(max(temps)) if temps else None,
            "low": rnd1(min(temps)) if temps else None,
            # None: the source has no rain forecast for this day (the views then draw no rain).
            "rain": max(probs) if probs else None,
            "icon": day_icon([w for w in ws if w["_t"].hour in DAY_HOURS]),
            # None: UV index not requested or not delivered (Bright Sky has none).
            "uv": uv.get(d.isoformat()),
        })
        if len(days) == DAYS:
            break

    return {
        "days": days,
        "now": {
            "temp": now["temp"] if now else None,
            "icon": now["icon"] if now else "cloudy",
        },
        "station": station,
        "source": source,
        "reason": reason,
        # Local time of the current record, e.g. "2026-10-09T10:00:00+02:00".
        "updated": now["updated"] if now else "",
    }
