"""Weekly demand forecast.

For each item, usage is summed per week over the last 8 weeks, and a
recency-weighted linear regression (scikit-learn) projects the next week. With
fewer than 3 weeks of data a weighted average is used. The result is kept
within 0.5x to 1.5x of the average so one odd week cannot swing it wildly.
Confidence goes up with the number of records and down with erratic weeks.

Pure functions only (no database), so they are easy to test."""
import math
from dataclasses import dataclass
from datetime import datetime, timezone

import numpy as np
from sklearn.linear_model import LinearRegression

from grocermind.limits import convert

MODEL_VERSION = "sklearn-wls-v1"
MIN_EVENTS = 3
MIN_HISTORY_DAYS = 7
MAX_WEEKS = 8


class InsufficientData(Exception):
    pass


@dataclass
class Event:
    name: str
    unit: str
    quantity: float
    at: datetime


@dataclass
class Forecast:
    name: str
    unit: str
    weekly_forecast: float
    current_quantity: float
    to_buy: float
    confidence: float
    days_left: int
    event_count: int


def name_key(name: str) -> str:
    k = name.strip().lower()
    if k.endswith("ies") and len(k) > 4:
        return k[:-3] + "y"
    if k.endswith("oes") and len(k) > 4:
        return k[:-2]
    if k.endswith("s") and not k.endswith("ss") and len(k) > 2:
        return k[:-1]
    return k


def guest_factor(guests: int, household_size: int) -> float:
    return 1 + max(0, guests) / max(1, household_size)


def _round_up(unit: str, v: float) -> float:
    if v <= 0:
        return 0.0
    if unit in ("pcs", "pack", "dozen", "pieces"):
        return float(math.ceil(v))
    if unit in ("g", "ml"):
        return math.ceil(v / 50) * 50.0
    return math.ceil(v * 2) / 2


def _next_week(totals_chrono, weeks):
    mean = sum(totals_chrono) / weeks
    if weeks >= 3:
        x = np.arange(weeks).reshape(-1, 1)
        y = np.array(totals_chrono, dtype=float)
        w = np.arange(1, weeks + 1, dtype=float)  # newer weeks count more
        pred = float(LinearRegression().fit(x, y, sample_weight=w).predict([[weeks]])[0])
        return min(max(pred, 0.5 * mean), 1.5 * mean)
    w = np.arange(1, weeks + 1, dtype=float)
    return float(np.average(totals_chrono, weights=w))


def _stock_in(unit, stock):
    """What is in the pantry, expressed in [unit]. [stock] is a number (already in that unit) or a
    list of (quantity, unit) rows for the item; rows in kg, g, L, ml, dozen or pcs are converted, rows
    in an unrelated unit (packs versus litres) are not counted."""
    if isinstance(stock, (int, float)):
        return float(stock)
    total = 0.0
    for qty, u in stock or []:
        converted = qty if not u else convert(qty, u, unit)
        if converted is not None:
            total += converted
    return total


def _forecast_item(group, current_qty, now, factor):
    if len(group) < 2:
        return None
    latest = max(group, key=lambda e: e.at)
    unit = latest.unit
    # Use the unit used most recently. Records in a compatible unit (g for kg, ml for L, pcs for
    # dozen) are converted instead of dropped; records in an unrelated unit are ignored.
    ev = []
    for e in group:
        q = convert(e.quantity, e.unit, unit)
        if q is not None:
            ev.append(Event(e.name, unit, q, e.at))
    if len(ev) < 2:
        return None

    earliest = min(e.at for e in ev)
    span_days = (now - earliest).total_seconds() / 86400
    weeks = max(1, min(MAX_WEEKS, math.ceil(span_days / 7)))

    recent_first = [0.0] * weeks
    for e in ev:
        age = (now - e.at).total_seconds() / 86400
        if age < 0:
            continue
        idx = max(0, math.ceil(age / 7) - 1)
        if idx < weeks:
            recent_first[idx] += e.quantity

    # the oldest week may only be partly covered by history; scale it up
    if span_days < weeks * 7:
        covered = span_days - 7 * (weeks - 1)
        if 0.5 < covered < 7:
            recent_first[-1] *= min(7 / covered, 3.0)

    chrono = list(reversed(recent_first))
    forecast = max(0.0, _next_week(chrono, weeks)) * factor
    if forecast <= 0:
        return None

    mean = sum(chrono) / weeks
    consistency = 0.5
    if weeks >= 2 and mean > 0:
        var = sum((x - mean) ** 2 for x in chrono) / weeks
        consistency = 1 - min(math.sqrt(var) / mean, 1.0)
    volume = min(len(ev) / 8, 1.0)
    confidence = min(max(0.2 + 0.4 * volume + 0.4 * consistency, 0.2), 0.95)

    current = max(0.0, _stock_in(unit, current_qty))
    to_buy = _round_up(unit, forecast - current)
    return Forecast(
        name=latest.name,
        unit=unit,
        weekly_forecast=round(forecast, 2),
        current_quantity=current,
        to_buy=to_buy,
        confidence=round(confidence, 2),
        days_left=int(current // max(forecast / 7, 1e-9)),
        event_count=len(ev),
    )


def predict(events, stock, now=None, guests=0, household_size=1):
    """events: list[Event] of consumption. stock: {name_key: quantity}."""
    now = now or datetime.now(timezone.utc)
    if len(events) < MIN_EVENTS:
        raise InsufficientData(f"Fewer than {MIN_EVENTS} usage records so far.")
    earliest = min(e.at for e in events)
    if (now - earliest).days < MIN_HISTORY_DAYS:
        raise InsufficientData(f"At least {MIN_HISTORY_DAYS} days of usage history are needed.")

    factor = guest_factor(guests, household_size)
    groups = {}
    for e in events:
        groups.setdefault(name_key(e.name), []).append(e)

    out = []
    for key, grp in groups.items():
        f = _forecast_item(grp, stock.get(key, 0.0), now, factor)
        if f:
            out.append(f)
    if not out:
        raise InsufficientData("No item has been used often enough to forecast yet.")
    out.sort(key=lambda f: (f.days_left, -f.to_buy))
    return out
