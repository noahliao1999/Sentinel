"""预演规则验证：回看最近 N 个交易日，检验预演计划的标签在次日是否真的有效。

口径：
- 验证区间：截至目标日（含）之前、且下一交易日已实现的最近 window 个交易日。
  例如目标日为最新交易日 12-18，则验证日为 11-20 ~ 12-17，看这些日子涨停股
  在各自下一交易日的真实表现。
- 标签：对每个验证日的涨停股，按「明日打板预演计划」同一套规则打分：
  封板强度（强封/一般/弱封，依赖东财封单、封板时间字段，历史日缺失时不计分）、
  次日再封概率（与预演相同的 next_limit 口径）、市场温度分档、昨日同梯队晋级率、
  主线行业热度、最高板与一字形态 → 优先级 重点 / 观察 / 回避 与定位标签。
- 结果：只取下一交易日本地真实日线（开盘、收盘、是否封板/触板/跌停），
  严格只使用验证日及之前的数据打标签，次日结果只用于事后评估。
- 输出：总体表现 + 各维度分组统计 + 逐日序列 + 重点/回避区分度结论。
  所有统计均为收盘后静态历史统计，不构成投资建议。
"""

from __future__ import annotations

import json
import statistics
from datetime import date

import pandas as pd

from . import limit_pools, limitup_playbook as pb, market, market_temperature, next_limit

WINDOW_DEFAULT = 20
WINDOW_MIN = 5
WINDOW_MAX = 40
TABLE_LOOKBACK = 420          # 与预演计划读取日线的回溯窗口一致，保证概率口径相同
MIN_GROUP_SAMPLES = 20        # 判断重点/回避区分度所需的最少样本条数

_DIM_SPECS = [
    ("bias", "优先级", "预演给出的重点 / 观察 / 回避，重点组应显著跑赢回避组"),
    ("setup", "定位标签", "按连板高度、一字形态与封板强度划分的定位"),
    ("seal_grade", "封板强度", "强封 / 一般 / 弱封（依赖东财封单与封板时间字段，历史日缺失时不计）"),
    ("boards", "连板梯队", "验证日当天是首板 / 2板 / 3板+"),
    ("temperature", "市场温度", "验证日收盘时的市场温度分档（冰点 / 偏冷 / 活跃 / 过热）"),
]

_BIAS_ORDER = [("focus", "重点"), ("watch", "观察"), ("avoid", "回避")]
_SETUP_ORDER = [
    ("one_word_first", "一字首板"), ("first_strong", "首板强封"),
    ("first_board", "首板"), ("first_weak", "首板弱封"),
    ("one_word_accel", "一字加速"), ("second_board", "二板接力"),
    ("one_word_high", "一字高标"), ("high_board", "高标连板"),
]
_GRADE_ORDER = [("strong", "强封"), ("normal", "一般"), ("weak", "弱封")]
_BOARD_ORDER = [("1", "首板"), ("2", "2板"), ("3+", "3板+")]
_TEMP_ORDER = [("ice", "冰点"), ("cool", "偏冷"), ("warm", "活跃"), ("hot", "过热")]

_DIM_ORDERS = {
    "bias": _BIAS_ORDER,
    "setup": _SETUP_ORDER,
    "seal_grade": _GRADE_ORDER,
    "boards": _BOARD_ORDER,
    "temperature": _TEMP_ORDER,
}


def _f(value) -> float | None:
    try:
        x = float(value)
    except (TypeError, ValueError):
        return None
    return x if x == x else None


def _rate(part: int, total: int) -> float:
    return round(part / total * 100.0, 1) if total else 0.0


def _r2(value: float | None) -> float | None:
    return round(value, 2) if value is not None else None


def _board_key(boards: int) -> str:
    return "1" if boards <= 1 else ("2" if boards == 2 else "3+")


# ---------------- 可替换的数据入口（测试时 monkeypatch） ----------------

def _load_table(day_iso: str) -> pd.DataFrame:
    return next_limit._table(day_iso, TABLE_LOOKBACK)


def _temp_map(day_iso: str, history: int) -> dict[str, dict]:
    """验证区间每个交易日的市场温度（本地日线口径，与预演市场环境同源）。"""
    try:
        _actual, rows = market_temperature._rows_for(day_iso, history)
    except Exception:
        return {}
    out: dict[str, dict] = {}
    for r in rows:
        _dims, score, _covered = market_temperature._score_row(r)
        if score is None:
            continue
        grade, key = market_temperature._grade(score)
        out[str(r["day"])] = {"available": True, "score": score,
                              "grade": grade, "grade_key": key}
    return out


def _odds_for_day(df: pd.DataFrame, codes: list[str], day_iso: str) -> dict[str, dict]:
    try:
        return next_limit.odds_batch(df, codes, day_iso)
    except Exception:
        return {}


def _cached_pool_items(day: date) -> dict[str, dict]:
    """读取该日东财榜单缓存（只读磁盘，不发起网络请求）；没有缓存返回空。"""
    try:
        f = limit_pools._cache_file(day)
        if not f.exists():
            return {}
        data = json.loads(f.read_text(encoding="utf-8"))
        if data.get("source") != "eastmoney":
            return {}
        return {str(x.get("code")): x for x in (data.get("limit_up") or [])}
    except Exception:
        return {}


# ---------------- 聚合 ----------------

def _new_agg() -> dict:
    return {"total": 0, "quoted": 0, "pct": [], "open": [], "red": 0,
            "promo": 0, "broken": 0, "down": 0, "big": 0}


def _add(agg: dict, out: dict | None) -> None:
    agg["total"] += 1
    if out is None:
        return
    agg["quoted"] += 1
    agg["pct"].append(out["pct"])
    if out.get("open_pct") is not None:
        agg["open"].append(out["open_pct"])
    if out["pct"] > 0:
        agg["red"] += 1
    if out["promo"]:
        agg["promo"] += 1
    if out["broken"]:
        agg["broken"] += 1
    if out["limit_down"]:
        agg["down"] += 1
    if out["big_drop"]:
        agg["big"] += 1


def _stat(agg: dict) -> dict:
    total = agg["total"]
    quoted = agg["quoted"]
    pct = agg["pct"]
    opens = agg["open"]
    return {
        "total": total,
        "quoted": quoted,
        "avg_pct": round(sum(pct) / len(pct), 2) if pct else None,
        "median_pct": round(statistics.median(pct), 2) if pct else None,
        "avg_open_pct": round(sum(opens) / len(opens), 2) if opens else None,
        "red_rate": _rate(agg["red"], quoted),
        "promotion_rate": _rate(agg["promo"], total),
        "broken_rate": _rate(agg["broken"], total),
        "limit_down_rate": _rate(agg["down"], total),
        "big_drop_rate": _rate(agg["big"], total),
    }


# ---------------- 主流程 ----------------

def _outcome(close: float | None, nrow) -> dict | None:
    """验证日涨停股在下一交易日的真实表现；下一交易日没有行情返回 None。"""
    if nrow is None or close is None or close <= 0:
        return None
    nc = _f(nrow.get("close"))
    if nc is None or nc <= 0:
        return None
    no = _f(nrow.get("open"))
    pct = (nc / close - 1.0) * 100.0
    sealed_next = bool(nrow.get("sealed_up"))
    return {
        "pct": pct,
        "open_pct": (no / close - 1.0) * 100.0 if no is not None and no > 0 else None,
        "promo": sealed_next,
        "broken": bool(nrow.get("touch_up")) and not sealed_next,
        "limit_down": bool(nrow.get("sealed_down")),
        "big_drop": pct <= -5.0,
    }


def _buckets_for(prev_df, today_df) -> dict[str, dict]:
    """验证日当天各梯队（按前一日连板数）的晋级率，与昨日追踪同口径。"""
    out: dict[str, dict] = {}
    if prev_df is None or len(prev_df) == 0:
        return out
    sealed_prev = prev_df[prev_df["sealed_up"].astype(bool)]
    today_sealed = set()
    if today_df is not None and len(today_df) > 0:
        today_sealed = set(today_df.index[today_df["sealed_up"].astype(bool)])
    for key in ("1", "2", "3+"):
        sub = sealed_prev[sealed_prev["boards"].astype(int).map(_board_key) == key]
        total = int(len(sub))
        if total == 0:
            continue
        promo = sum(1 for c in sub.index if c in today_sealed)
        out[key] = {"key": key, "total": total, "promotion_rate": _rate(promo, total)}
    return out


def review(day: date, window: int = WINDOW_DEFAULT) -> dict:
    """回看最近 window 个交易日，验证预演计划标签在次日的真实表现。"""
    days_available = market.available_trading_days()
    if not days_available:
        return {"available": False, "note": "本地暂无日线数据，请先拉取",
                "dimensions": [], "daily": [], "date": None}
    day_iso = day.isoformat()
    if day_iso not in days_available:
        earlier = [d for d in days_available if d <= day_iso]
        if not earlier:
            return {"available": False, "note": "本地没有该日期之前的行情数据",
                    "dimensions": [], "daily": [], "date": None}
        day_iso = earlier[-1]
    win = max(WINDOW_MIN, min(int(window), WINDOW_MAX))

    try:
        raw = _load_table(day_iso)
    except Exception:
        raw = None
    if raw is None or raw.empty:
        return {"available": False, "date": day_iso,
                "note": "本地日线样本不足，无法验证预演规则",
                "dimensions": [], "daily": []}

    raw = raw.sort_values(["ts_code", "trade_date"], kind="mergesort")
    raw = raw.copy()
    raw["trade_date"] = raw["trade_date"].astype(str).str[:10]
    all_days = sorted(set(raw["trade_date"].tolist()))
    if day_iso not in all_days:
        earlier = [d for d in all_days if d <= day_iso]
        if not earlier:
            return {"available": False, "date": day_iso,
                    "note": "本地日线样本不足，无法验证预演规则",
                    "dimensions": [], "daily": []}
        day_iso = earlier[-1]
    idx_of = {d: i for i, d in enumerate(all_days)}
    if idx_of[day_iso] < 1:
        return {"available": False, "date": day_iso,
                "note": "至少需要两个交易日才能验证次日表现",
                "dimensions": [], "daily": []}

    # 可验证日：日期 < 目标日（其下一交易日 <= 目标日且已实现），取最近 win 个
    valid = [d for d in all_days if d < day_iso][-win:]
    if not valid:
        return {"available": False, "date": day_iso,
                "note": "至少需要两个交易日才能验证次日表现",
                "dimensions": [], "daily": []}

    needed = set(valid)
    for d in valid:
        i = idx_of[d]
        needed.add(all_days[i + 1])
        if i > 0:
            needed.add(all_days[i - 1])
    sub = raw[raw["trade_date"].isin(needed)]
    by_day = {d: g.set_index("ts_code") for d, g in sub.groupby("trade_date")}

    try:
        names = market._name_map()
    except Exception:
        names = {}
    try:
        industries = market._load_industry()
    except Exception:
        industries = {}

    temp_map = _temp_map(day_iso, win + 2)

    dims_acc: dict[str, dict[str, dict]] = {k: {} for k, _, _ in _DIM_SPECS}
    overall = _new_agg()
    daily_rows: list[dict] = []

    for d in valid:
        i = idx_of[d]
        nd = all_days[i + 1]
        today_df = by_day.get(d)
        next_df = by_day.get(nd)
        if today_df is None or today_df.empty or next_df is None or next_df.empty:
            continue
        lu = today_df[today_df["sealed_up"].astype(bool)]
        if lu.empty:
            continue

        cached = _cached_pool_items(date.fromisoformat(d))
        rows_src = []
        items: list[dict] = []
        for ts, row in lu.iterrows():
            code6 = str(ts).split(".")[0]
            base = cached.get(code6)
            if base:
                item = dict(base)
                item["ts_code"] = ts
                item["code"] = code6
                item["boards"] = int(base.get("boards") or row.get("boards") or 1)
                item["one_word"] = bool(base.get("one_word"))
                item["t_word"] = bool(base.get("t_word"))
            else:
                boards_v = int(row.get("boards") or 1)
                t_word = bool(row.get("t_word"))
                item = {
                    "code": code6, "ts_code": ts,
                    "name": names.get(ts, "") or "",
                    "industry": industries.get(ts, "") or "",
                    "close": _f(row.get("close")),
                    "boards": boards_v,
                    "one_word": bool(row.get("one_word")),
                    "t_word": t_word,
                    "open_times": 1 if t_word else None,
                    "fund_wan": None, "float_mv_yi": None,
                    "first_time": "", "last_time": "",
                }
            items.append(item)
            rows_src.append((ts, row))

        heat = pb._industry_heat(items)
        max_board = max(int(it["boards"]) for it in items)
        prev_df = by_day.get(all_days[i - 1]) if i > 0 else None
        buckets = _buckets_for(prev_df, today_df)
        odds_map = _odds_for_day(raw, [it["ts_code"] for it in items], d)
        temp = temp_map.get(d) or {"available": False}

        day_bias_acc = {k: _new_agg() for k in ("focus", "watch", "avoid")}

        for it, (ts, row_src) in zip(items, rows_src):
            grade = pb.seal_grade(it)
            setup_key, setup_label, _resume = pb._setup(it)
            odds = odds_map.get(it["ts_code"]) if isinstance(odds_map, dict) else None
            bucket = buckets.get(_board_key(int(it["boards"])))
            heat_cell = heat.get(str(it.get("industry") or "").strip())
            _score, bias = pb._score(it, grade, odds, temp, bucket, heat_cell, max_board)

            nrow = next_df.loc[ts] if ts in next_df.index else None
            if nrow is not None and not isinstance(nrow, pd.Series):
                nrow = None
            out = _outcome(_f(row_src.get("close")), nrow)

            _add(overall, out)
            _add(day_bias_acc.setdefault(bias, _new_agg()), out)

            labels = [("bias", bias, pb.BIAS_LABELS.get(bias, bias))]
            if setup_key:
                labels.append(("setup", setup_key, setup_label))
            if grade:
                labels.append(("seal_grade", grade, pb.GRADE_LABELS.get(grade, grade)))
            bkey = _board_key(int(it["boards"]))
            labels.append(("boards", bkey, dict(_BOARD_ORDER)[bkey]))
            if temp.get("available") and temp.get("grade_key"):
                gk = str(temp["grade_key"])
                labels.append(("temperature", gk, dict(_TEMP_ORDER).get(gk, temp.get("grade") or gk)))

            for dim_key, gkey, _glabel in labels:
                cell = dims_acc[dim_key].setdefault(gkey, _new_agg())
                _add(cell, out)

        day_pct_overall = _day_pct(day_bias_acc)
        daily_rows.append({
            "date": d,
            "next_date": nd,
            "total": sum(a["total"] for a in day_bias_acc.values()),
            "quoted": sum(a["quoted"] for a in day_bias_acc.values()),
            "focus_count": day_bias_acc.get("focus", _new_agg())["total"],
            "watch_count": day_bias_acc.get("watch", _new_agg())["total"],
            "avoid_count": day_bias_acc.get("avoid", _new_agg())["total"],
            "focus_avg_pct": _avg(day_bias_acc.get("focus", _new_agg())),
            "watch_avg_pct": _avg(day_bias_acc.get("watch", _new_agg())),
            "avoid_avg_pct": _avg(day_bias_acc.get("avoid", _new_agg())),
            "avg_pct": day_pct_overall,
            "promotion_rate": _rate(
                sum(a["promo"] for a in day_bias_acc.values()),
                sum(a["total"] for a in day_bias_acc.values()),
            ),
        })

    if overall["total"] == 0:
        return {"available": False, "date": day_iso,
                "note": "验证区间内没有可统计的涨停样本",
                "dimensions": [], "daily": []}

    dimensions = []
    for dim_key, label, desc in _DIM_SPECS:
        order = _DIM_ORDERS[dim_key]
        order_map = dict(order)
        acc = dims_acc[dim_key]
        groups = []
        for gkey, glabel in order:
            a = acc.get(gkey)
            if not a or a["total"] == 0:
                continue
            st = _stat(a)
            st["key"] = gkey
            st["label"] = glabel
            groups.append(st)
        for gkey, a in acc.items():
            if gkey in order_map or not a["total"]:
                continue
            st = _stat(a)
            st["key"] = gkey
            st["label"] = gkey
            groups.append(st)
        dimensions.append({
            "key": dim_key, "label": label, "desc": desc, "groups": groups,
        })

    bias_groups = next((d["groups"] for d in dimensions if d["key"] == "bias"), [])
    by_bias = {g["key"]: g for g in bias_groups}
    focus = by_bias.get("focus")
    avoid = by_bias.get("avoid")
    if (not focus or not avoid or focus["total"] < MIN_GROUP_SAMPLES
            or avoid["total"] < MIN_GROUP_SAMPLES):
        summary = {
            "verdict_key": "insufficient",
            "verdict": (
                f"重点 {focus['total'] if focus else 0} 条、回避 {avoid['total'] if avoid else 0} 条，"
                f"样本仍偏少（每组至少 {MIN_GROUP_SAMPLES} 条），暂不足以判断优先级规则的区分度。"
            ),
            "spread_pct": None,
            "focus_avg_pct": focus["avg_pct"] if focus else None,
            "avoid_avg_pct": avoid["avg_pct"] if avoid else None,
            "focus_promotion_rate": focus["promotion_rate"] if focus else None,
            "avoid_promotion_rate": avoid["promotion_rate"] if avoid else None,
            "focus_total": focus["total"] if focus else 0,
            "avoid_total": avoid["total"] if avoid else 0,
        }
    else:
        fa = focus["avg_pct"] if focus["avg_pct"] is not None else 0.0
        aa = avoid["avg_pct"] if avoid["avg_pct"] is not None else 0.0
        spread = round(fa - aa, 2)
        if spread >= 1.5:
            vkey = "good"
            tail = "重点 / 回避的区分度较明显，优先级规则方向有效。"
        elif spread >= 0.3:
            vkey = "mild"
            tail = "有一定区分度，但仍需结合个股定位与竞价确认。"
        elif spread > -0.3:
            vkey = "flat"
            tail = "两组表现接近，优先级标签的区分度不明显。"
        else:
            vkey = "inverted"
            tail = "重点组反而跑输回避组，规则近期失效，应降低对优先级标签的依赖。"
        summary = {
            "verdict_key": vkey,
            "verdict": (
                f"近 {len(daily_rows)} 个交易日：重点组次日平均 {fa:+.2f}%"
                f"（{focus['total']} 条，晋级率 {focus['promotion_rate']}%），"
                f"回避组 {aa:+.2f}%（{avoid['total']} 条，晋级率 {avoid['promotion_rate']}%），"
                f"差值 {spread:+.2f} 个百分点。{tail}"
            ),
            "spread_pct": spread,
            "focus_avg_pct": focus["avg_pct"],
            "avoid_avg_pct": avoid["avg_pct"],
            "focus_promotion_rate": focus["promotion_rate"],
            "avoid_promotion_rate": avoid["promotion_rate"],
            "focus_total": focus["total"],
            "avoid_total": avoid["total"],
        }

    note = (
        "验证口径：对验证区间每个交易日的涨停股，按「明日预演计划」同一套规则打分得到"
        "优先级 / 定位 / 封板强度 / 连板梯队 / 市场温度标签，再看它们下一交易日的真实表现"
        "（本地日线涨幅、是否封板/炸板/跌停/大跌）。历史日封板强度依赖东财榜单缓存，"
        "缺失时该项不计分也不展示。晋级/炸板/跌停/大跌率分母为分组总数，收红率与均价只按"
        "次日有行情的样本计算。均为收盘后静态历史统计，不构成投资建议。"
    )

    return {
        "available": True,
        "date": day_iso,
        "window": win,
        "start": daily_rows[0]["date"],
        "end": daily_rows[-1]["date"],
        "days": len(daily_rows),
        "stock_days": overall["total"],
        "overall": _stat(overall),
        "dimensions": dimensions,
        "summary": summary,
        "daily": daily_rows,
        "note": note,
    }


def _avg(agg: dict) -> float | None:
    pct = agg.get("pct") or []
    return round(sum(pct) / len(pct), 2) if pct else None


def _day_pct(day_acc: dict[str, dict]) -> float | None:
    total = 0
    count = 0
    for a in day_acc.values():
        for v in a.get("pct") or []:
            total += v
            count += 1
    return round(total / count, 2) if count else None
