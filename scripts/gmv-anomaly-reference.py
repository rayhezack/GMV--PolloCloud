"""Independent Python reference for cross-checking the production TypeScript detector.
Reads an exported D1 result, uses only calendar dates preceding each evaluated day,
and emits a 90-day reference. No production writes, network or model calls.
"""
import datetime as dt
import json
import math
import statistics as stats
import sys
from collections import defaultdict

source = json.load(open(sys.argv[1]))
records = source[0]['results']
series = defaultdict(dict)
for row in records:
    value = row['gmv_usd']
    if value is None or not math.isfinite(value):
        raise ValueError('Invalid source GMV')
    key, day = row['platform'], row['period']
    series[key][day] = series[key].get(day, 0) + value

def move(day, n):
    return str(dt.date.fromisoformat(day) + dt.timedelta(days=n))

def saturday(day):
    return move(day, -((dt.date.fromisoformat(day).weekday() + 2) % 7))

def percentile(values, p):
    ordered = sorted(values)
    index = (len(ordered) - 1) * p
    lo, hi = math.floor(index), math.ceil(index)
    return ordered[lo] + (ordered[hi] - ordered[lo]) * (index - lo)

def same_weekday_band(values, day):
    points = [(move(day, -7 * k), values.get(move(day, -7 * k))) for k in range(1, 5)]
    available = [v for _, v in points if v is not None]
    if len(available) < 3 or stats.median(available) <= 0:
        return None
    center = stats.median(available)
    mad = stats.median(abs(v - center) for v in available)
    radius = max(center * .1, 4.4478 * mad)
    return {'median': center, 'lower': max(0, center - radius), 'upper': center + radius}

def side(value, band):
    return 'up' if value > band['upper'] else 'down' if value < band['lower'] else None

def evaluate(values, day):
    historical = {d: v for d, v in values.items() if d <= day and v >= 0}
    result = {'status': 'inconclusive', 'reason': 'missing_comparison', 'windows': []}
    current, yesterday, last_week = [historical.get(move(day, -k)) for k in [0, 1, 7]]
    if current is None or yesterday is None or last_week is None or min(yesterday, last_week) <= 0:
        return result
    week_keys = sorted({saturday(d) for d in historical if saturday(d) < saturday(day)})
    complete = [w for w in week_keys if all(move(w, k) in historical for k in range(7))][-12:]
    if len(complete) < 12:
        return {**result, 'reason': 'insufficient_history'}
    samples = [move(w, k) for w in complete for k in range(7)]
    comparisons = {}
    for label, lag, baseline in [('day', 1, yesterday), ('week', 7, last_week)]:
        changes = [historical[d] / historical[move(d, -lag)] - 1 for d in samples if historical.get(move(d, -lag), 0) > 0]
        low, high = min(-.1, percentile(changes, .05)), max(.1, percentile(changes, .95))
        change = current / baseline - 1
        direction = 'up' if change >= high else 'down' if change <= low else None
        comparisons[label] = {'change': change, 'thresholds': {'lower': low, 'upper': high}, 'candidate': direction, 'historyCount': len(changes)}
    band = same_weekday_band(historical, day)
    if not band:
        return {**result, 'reason': 'insufficient_history'}
    level_side = side(current, band)
    accepted = []
    for label, c in comparisons.items():
        direction = c['candidate']
        if not direction or direction != level_side:
            continue
        if label == 'day' and ((direction == 'up' and comparisons['week']['change'] < .1) or (direction == 'down' and comparisons['week']['change'] > -.1)):
            continue
        accepted.append({'window': label, 'direction': direction})
    if accepted:
        status, reason = 'anomaly', 'confirmed'
    else:
        previous_band = same_weekday_band(historical, move(day, -1))
        previous_side = side(yesterday, previous_band) if previous_band else None
        high_base = level_side is None and comparisons['day']['candidate'] == 'down' and previous_side == 'up' and comparisons['week']['change'] > -.1
        low_base = level_side is None and comparisons['day']['candidate'] == 'up' and previous_side == 'down' and comparisons['week']['change'] < .1
        status = 'base_effect' if high_base or low_base else 'normal'
        reason = 'high_base_return' if high_base else 'low_base_return' if low_base else 'baseline_conflict' if any(c['candidate'] for c in comparisons.values()) else 'within_range'
    return {'status': status, 'reason': reason, 'windows': accepted, 'comparisons': comparisons, 'reference': band}

latest = min(max(series[p]) for p in ['all', 'web', 'app'])
results = []
for i in range(89, -1, -1):
    day = move(latest, -i)
    for platform in ['all', 'web', 'app']:
        results.append({'period': day, 'platform': platform, **evaluate(series[platform], day)})
# Independent source-level accounting, before checking the detector.
source_checks = []
for day in sorted(set(series['all']) & set(series['web']) & set(series['app'])):
    error = series['all'][day] - series['web'][day] - series['app'][day]
    if abs(error) > .01:
        source_checks.append({'period': day, 'allMinusWebApp': error})
print(json.dumps({'latestDay': latest, 'results': results, 'sourceDifferences': source_checks}, ensure_ascii=False))
