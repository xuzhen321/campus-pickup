"""重建演示数据：闸机进出站记录 + 750 件已取件 / 40 件待取件包裹。

思路：每件已取件的包裹对应一次「到站」，用户在闸机刷一次卡进站、取完再刷卡出站，
两条时间戳之间的差就是停留时长——这既是真实业务里能拿到的最干净的数据，
也是错峰计划唯一需要的输入。少量「进站但没取件」的记录（比如进来问事、替人看货架）
同样会记下来，用来校准「不排队也要花的时间」。

用法（在项目根目录）：python backend/data/make_demo.py
"""

import json
import random
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

SHANGHAI = timezone(timedelta(hours=8))
SEED = 20261123
FIRST_DAY = date(2026, 10, 31)
LAST_DAY = date(2026, 11, 26)

# 每半小时的到站人数（工作日 / 周末），午间与傍晚是高峰
WEEKDAY_RATE = {
    10: 1.2, 10.5: 1.4, 11: 1.8, 11.5: 2.4, 12: 2.8, 12.5: 2.0, 13: 1.5, 13.5: 1.1,
    14: 0.9, 14.5: 0.8, 15: 0.8, 15.5: 0.9, 16: 1.1, 16.5: 1.4, 17: 2.2, 17.5: 2.6,
    18: 2.2, 18.5: 1.6, 19: 1.1, 19.5: 0.7,
}
WEEKEND_RATE = {
    10: 0.9, 10.5: 1.0, 11: 1.2, 11.5: 1.4, 12: 1.7, 12.5: 1.5, 13: 1.3, 13.5: 1.2,
    14: 1.3, 14.5: 1.5, 15: 1.7, 15.5: 1.8, 16: 1.8, 16.5: 1.6, 17: 1.4, 17.5: 1.1,
    18: 0.9, 18.5: 0.6,
}
WEEKDAY_FACTOR = {0: 1.05, 1: 0.95, 2: 0.96, 3: 1.0, 4: 1.15, 5: 1.05, 6: 0.9}
SHELVES = ["A1", "A2", "B1", "B2", "C1", "C2"]
CARRIERS = ["示例甲快递", "示例乙快递", "示例丙快递", "示例丁快递"]


def day_slots(day):
    weekend = day.weekday() >= 5
    table = WEEKEND_RATE if weekend else WEEKDAY_RATE
    closing = 19 if weekend else 20
    hour, minute = 10, 0
    while hour < closing:
        yield hour * 60 + minute, table[hour + minute / 60]
        minute += 30
        if minute == 60:
            hour, minute = hour + 1, 0


def build(rng):
    parcels, visits = [], []
    serial = 0
    day = FIRST_DAY
    while day <= LAST_DAY:
        factor = WEEKDAY_FACTOR[day.weekday()] * rng.uniform(0.85, 1.15)
        for minutes, rate in day_slots(day):
            people = 0 if rate < 0.7 else int(round(rng.gauss(rate * factor, 0.7)))
            people = max(0, people)
            for _ in range(people):
                serial += 1
                picked_up = datetime.combine(day, datetime.min.time(), SHANGHAI) + timedelta(minutes=minutes + rng.uniform(0, 29))
                service = rng.uniform(0.6, 2.4)
                find = 0.6
                walk = rng.uniform(1.1, 2.3)
                # 高峰排队更久：到达强度越高，多花的时间期望值越大
                peak = max(0.0, rate - 1.0)
                wait = min(44.0, rng.expovariate(1 / (0.5 + peak * 3.4)))
                dwell = walk + find + service + wait
                enter = picked_up - timedelta(minutes=dwell)

                shelf = rng.choice(SHELVES)
                level = rng.randint(1, 5)
                suffix = rng.randint(1000, 9999)
                parcels.append({
                    "parcel_id": f"P{serial:04d}",
                    "code": f"SF{day:%y%m%d}{serial:04d}",
                    "carrier": rng.choice(CARRIERS),
                    "tracking_suffix": f"{suffix:04d}",
                    "status": "picked_up",
                    "arrived_at": (picked_up - timedelta(hours=rng.uniform(3, 26))).isoformat(),
                    "shelved_at": (picked_up - timedelta(hours=rng.uniform(2, 25))).isoformat(),
                    "notified_at": (picked_up - timedelta(hours=rng.uniform(1.5, 24))).isoformat(),
                    "picked_up_at": picked_up.isoformat(),
                    "shelf_id": shelf,
                    "level": f"{level:02d}",
                    "suffix": f"{suffix:04d}",
                    "notification_text": f"【校园东区示例驿站】{shelf}-{level:02d}-{suffix:04d} 的包裹已入库，请到 {shelf} 货架第 {level} 层取件。",
                })
                visits.append({
                    "enter_at": enter.isoformat(),
                    "exit_at": picked_up.isoformat(),
                    "picked": 1,
                    "source": "demo",
                })

            # 进站但没取件的人：进来问事、陪朋友、没找到包裹就走了
            if rng.random() < 0.16:
                enter = datetime.combine(day, datetime.min.time(), SHANGHAI) + timedelta(minutes=minutes + rng.uniform(0, 29))
                dwell = rng.uniform(1.2, 2.6) + rng.uniform(0.0, max(0.0, rate - 1.0) * 1.6)
                visits.append({
                    "enter_at": enter.isoformat(),
                    "exit_at": (enter + timedelta(minutes=dwell)).isoformat(),
                    "picked": 0,
                    "source": "demo",
                })
        day += timedelta(days=1)

    # 40 件待取件：最近两天入库，分布在各货架
    waiting_day = LAST_DAY
    for _ in range(40):
        serial += 1
        arrived = datetime.combine(waiting_day, datetime.min.time(), SHANGHAI) + timedelta(hours=10, minutes=rng.uniform(0, 540))
        shelf = rng.choice(SHELVES)
        level = rng.randint(1, 5)
        suffix = rng.randint(1000, 9999)
        parcels.append({
            "parcel_id": f"P{serial:04d}",
            "code": f"SF{waiting_day:%y%m%d}{serial:04d}",
            "carrier": rng.choice(CARRIERS),
            "tracking_suffix": f"{suffix:04d}",
            "status": "waiting_for_pickup",
            "arrived_at": arrived.isoformat(),
            "shelved_at": (arrived + timedelta(minutes=rng.uniform(5, 30))).isoformat(),
            "notified_at": (arrived + timedelta(minutes=rng.uniform(31, 40))).isoformat(),
            "picked_up_at": None,
            "shelf_id": shelf,
            "level": f"{level:02d}",
            "suffix": f"{suffix:04d}",
            "notification_text": f"【校园东区示例驿站】{shelf}-{level:02d}-{suffix:04d} 的包裹已入库，请到 {shelf} 货架第 {level} 层取件。",
        })
    visits.sort(key=lambda row: row["enter_at"])
    return parcels, visits


def main():
    rng = random.Random(SEED)
    parcels, visits = build(rng)
    source = Path(__file__).with_name("demo.json")
    data = json.loads(source.read_text(encoding="utf-8"))
    for stale in ("arrivals", "queue_observations"):
        data.pop(stale, None)
    data["parcels"] = parcels
    data["visits"] = visits
    data["station"].pop("service_minutes", None)
    data["station"].pop("counters", None)
    meta = data["meta"]
    for stale in ("arrivals_sampling", "arrivals_window", "queue_sampling", "queue_duration_definition"):
        meta.pop(stale, None)
    meta["visit_sampling"] = "闸机刷卡：进站记一次，出站记一次；取件确认在同一段停留里。" 
    meta["visit_duration_definition"] = "exit_at 减去 enter_at，即用户在场内停留的分钟数。"
    meta["parcels_note"] = "已取件包裹的取件时刻就是对应那次停留的出站时刻；待取件包裹只出现在“我的待取包裹”。"
    meta["suggested_holdout_start"] = "2026-11-18"
    source.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    picked = sum(1 for visit in visits if visit["picked"])
    print(f"包裹 {len(parcels)} 件（已取件 {picked}，待取件 {len(parcels) - picked}），进出站记录 {len(visits)} 条")


if __name__ == "__main__":
    main()
