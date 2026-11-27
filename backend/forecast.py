"""错峰计划：用「进站刷卡 → 出站刷卡」的停留时长估计排队时间。

数据长这样（每条 = 一次到站）：

    {"enter_at": "2026-11-24T12:00:41+08:00",
     "exit_at":  "2026-11-24T12:12:19+08:00",
     "picked":   1}

算法分三步：

1. 停留时长 dwell = 出站 - 进站，里面包含「走进来 + 找货架 + 排队 + 核验」。
2. 用同一取件件数下最安静那段（20% 分位）的停留时长当作「完全不排队也要花的时间」，
   超出部分就是这个人这次多花的等待：wait = max(0, dwell - baseline)。
   取件 0 件、1 件、2 件以上分别算 baseline，因为找的件数不同、基础耗时也不同。
3. 按「是否周末 × 半小时」分桶，取 wait 的中位数作为该时段的预计排队，
   Q1/Q3 作为「常见范围」。样本不足 6 条时并入相邻半小时，仍不足则不给估算。
"""

from collections import defaultdict
from datetime import datetime, time, timedelta, timezone
from math import ceil
from statistics import median, quantiles

SHANGHAI = timezone(timedelta(hours=8))
SLOT_MINUTES = 30
MIN_SAMPLES = 6
BASELINE_QUANTILE = 0.2
MIN_DWELL_MINUTES = 0.5
MAX_DWELL_MINUTES = 180.0
MAX_PICKED = 2


def ceil_slot(value):
    start = value.replace(minute=value.minute // SLOT_MINUTES * SLOT_MINUTES, second=0, microsecond=0)
    return start if start == value else start + timedelta(minutes=SLOT_MINUTES)


def minutes_between(start, end):
    return (end - start).total_seconds() / 60


def picked_bucket(picked):
    return max(0, min(MAX_PICKED, int(picked or 0)))


class StationForecast:
    def __init__(self, station, rows):
        self.station = station
        # 每条：(进站本地时间, 停留分钟, 取件件数, 等待分钟)
        self.visits = []
        for enter_at, exit_at, picked in rows:
            if not enter_at or not exit_at:
                continue
            enter = datetime.fromisoformat(enter_at)
            exit_at = datetime.fromisoformat(exit_at)
            dwell = minutes_between(enter, exit_at)
            if dwell < MIN_DWELL_MINUTES or dwell > MAX_DWELL_MINUTES:
                continue
            self.visits.append((enter.astimezone(SHANGHAI), dwell, picked_bucket(picked)))
        self.baseline = self._baseline()
        self.waits = [
            (moment, max(0.0, dwell - self.baseline.get(picked, 0.0)), dwell, picked)
            for moment, dwell, picked in self.visits
        ]
        self.buckets = defaultdict(list)
        for moment, wait, dwell, picked in self.waits:
            self.buckets[self.section(moment)].append((wait, dwell, picked))
        self.latest = max((moment for moment, *_ in self.visits), default=None)
        self.days = len({moment.date() for moment, *_ in self.visits})

    def _baseline(self):
        """每种取件件数下，「不排队也要花的时间」= 停留时长的低分位。"""
        grouped = defaultdict(list)
        for _, dwell, picked in self.visits:
            grouped[picked].append(dwell)
        return {
            picked: round(quantiles(dwells, n=100, method="inclusive")[int(BASELINE_QUANTILE * 100) - 1], 2)
            for picked, dwells in grouped.items()
            if len(dwells) >= 5
        }

    @staticmethod
    def section(moment):
        return moment.weekday() >= 5, moment.hour * 60 + moment.minute // SLOT_MINUTES * SLOT_MINUTES

    def _pool(self, weekend, slot):
        return [
            record
            for (is_weekend, start), records in self.buckets.items()
            if weekend == is_weekend and abs(start - slot) <= SLOT_MINUTES
            for record in records
        ]

    def estimate(self, moment):
        weekend, slot = self.section(moment)
        matched = self.buckets.get((weekend, slot), [])
        basis = "同类日期 · 同一时段"
        if len(matched) < MIN_SAMPLES:
            matched = self._pool(weekend, slot)
            basis = "同类日期 · 相邻时段"
        if len(matched) < MIN_SAMPLES:
            return None
        waits = [record[0] for record in matched]
        # 非排队耗时 = 停留时长里扣掉等待后剩下的部分
        overhead = [min(record[1], self.baseline.get(record[2], record[1])) for record in matched]
        lower, _, upper = quantiles(waits, method="inclusive")
        days = self.days or 1
        return {
            "wait_minutes": round(median(waits), 1),
            "usual_low_minutes": round(lower, 1),
            "usual_high_minutes": round(upper, 1),
            "service_minutes": round(median(overhead), 1),
            "visitors_per_slot": round(len(matched) / days, 1),
            "samples": len(matched),
            "basis": basis,
        }

    def recommendations(self, day, earliest, latest, trip=None, now=None):
        if earliest >= latest:
            raise ValueError("请将结束时间设在开始时间之后。")
        now = now or datetime.now(SHANGHAI)
        opening, closing = self.station["operating_hours"]["weekend" if day.weekday() >= 5 else "weekday"]
        opens_at, closes_at = (datetime.combine(day, time.fromisoformat(value), SHANGHAI) for value in (opening, closing))
        first = max(datetime.combine(day, earliest, SHANGHAI), opens_at, now)
        last = min(datetime.combine(day, latest, SHANGHAI), closes_at)

        def estimate_at(arrival):
            if arrival >= closes_at:
                return None
            estimate = self.estimate(arrival)
            if estimate is None:
                return None
            return {
                "time": arrival.strftime("%H:%M"),
                "queue_time": arrival.strftime("%H:%M"),
                "walk_minutes": None,
                "search_minutes": None,
                "total_minutes": None,
                "may_finish_after_close": False,
                **estimate,
            }

        candidates = []
        slot = ceil_slot(first)
        while slot <= last and slot < closes_at:
            estimate = estimate_at(slot)
            if estimate:
                candidates.append(estimate)
            slot += timedelta(minutes=SLOT_MINUTES)
        candidates.sort(key=lambda option: (option["wait_minutes"], option["time"]))
        now_estimate = estimate_at(now) if now.date() == day and opens_at <= now < closes_at else None
        message = None
        if not candidates:
            message = "所选范围内没有可推荐的到站时段，请调整时间范围。" if first >= last else "暂无可用估算，请扩大到站时间范围。"
        return {
            "candidates": candidates,
            "now": now_estimate,
            "opening_hours": [opening, closing],
            "latest_sample": self.latest.date().isoformat() if self.latest else None,
            "message": message,
            "assumptions": {"dwell_source": "进站刷卡到出站刷卡的停留时长", "baseline_quantile": BASELINE_QUANTILE},
        }

    def backtest(self, split_day):
        train_rows = [
            (moment.isoformat(), (moment + timedelta(minutes=dwell)).isoformat(), picked)
            for moment, dwell, picked in self.visits if moment.date() < split_day
        ]
        if not train_rows:
            return {"train_count": 0, "test_count": 0, "mae_minutes": None, "peak_count": 0, "peak_mae_minutes": None}
        train = StationForecast(self.station, train_rows)
        errors, peak_errors = [], []
        for moment, wait, _, _ in self.waits:
            if moment.date() < split_day:
                continue
            estimate = train.estimate(moment)
            if not estimate:
                continue
            error = abs(wait - estimate["wait_minutes"])
            errors.append(error)
            if moment.weekday() < 5 and (moment.hour == 12 or 17 <= moment.hour < 19):
                peak_errors.append(error)
        return {
            "train_count": len(train_rows),
            "test_count": len(errors),
            "mae_minutes": round(sum(errors) / len(errors), 2) if errors else None,
            "peak_count": len(peak_errors),
            "peak_mae_minutes": round(sum(peak_errors) / len(peak_errors), 2) if peak_errors else None,
        }
