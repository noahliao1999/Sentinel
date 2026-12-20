"""昨日涨停今日追踪：上一交易日封板股在目标交易日的表现。

口径：
- 昨日涨停名单取打板四池的「涨停板」：近期交易日优先东方财富盘后榜单
  （含连板数、一字/回封），取不到时由本地日线近似；目标日与昨日之间按
  本地已有交易日序列相邻确定，不跳空。
- 今日表现取目标日本地真实日线（收盘后静态数据，非实时）：
  开盘/最高/收盘相对昨收的涨跌幅，以及统一走 market_rules.limit_status
  判定的状态：晋级（今日收盘封板）、炸板（触板未封）、跌停、红盘/绿盘/平盘、停牌。
- 统计均值与红盘率只按今日有行情的股票计算；晋级率/炸板率/跌停率分母为昨日涨停总数。
- 历史序列只回看目标日及之前的交易日；历史日按本地日线近似，目标日与详情同源。
"""

from __future__ import annotations

import statistics
from datetime import date

from ..market_rules import limit_status
from . import limit_pools, market


def _f(value) -> float | None:
    try:
        x = float(value)
    except (TypeError, ValueError):
        return None
    return x if x == x else None


def _r2(value: float | None) -> float | None:
    return round(value, 2) if value is not None else None


def _rate(part: int, total: int) -> float:
    return round(part / total * 100.0, 1) if total else 0.0


def _today_rows(day: date) -> dict[str, object]:
    frame = market._day_frame(day)
    rows: dict[str, object] = {}
    if frame is None or frame.empty:
        return rows
    for row in frame.itertuples(index=False):
        rows[str(row.ts_code)] = row
    return rows


def _eval(code: str, name: str, row, boards: int) -> dict:
    """由今日本地日线算该股相对昨收的开盘/最高/收盘涨幅与状态。"""
    close = _f(getattr(row, "close", None))
    high = _f(getattr(row, "high", None))
    low = _f(getattr(row, "low", None))
    open_ = _f(getattr(row, "open", None))
    pre = _f(getattr(row, "pre_close", None))
    pct = _f(getattr(row, "pct_chg", None))
    if pct is None and pre and close is not None and pre > 0:
        pct = (close / pre - 1.0) * 100.0
    if pre is None and close is not None and pct is not None and pct > -100:
        pre = close / (1.0 + pct / 100.0)

    def rel(price: float | None) -> float | None:
        if price is None or pre is None or pre <= 0:
            return None
        return round((price / pre - 1.0) * 100.0, 2)

    if None not in (pre, high, low, close):
        st = limit_status(pre, high, low, close, code, name, open_price=open_)
    else:
        st = {"touch_up": False, "sealed_up": False, "sealed_down": False}

    if st.get("sealed_up"):
        status, status_label = "promoted", f"晋级{boards + 1}板"
    elif st.get("sealed_down"):
        if st.get("touch_up"):
            status, status_label = "limit_down", "天地板"
        else:
            status, status_label = "limit_down", "跌停"
    elif st.get("touch_up"):
        status, status_label = "broken", "炸板"
    elif pct is None:
        status, status_label = "unknown", "—"
    elif pct > 0:
        status, status_label = "up", "红盘"
    elif pct < 0:
        status, status_label = "down", "绿盘"
    else:
        status, status_label = "flat", "平盘"

    amount = _f(getattr(row, "amount", None))
    return {
        "today_close": _r2(close),
        "today_pct": _r2(pct),
        "open_pct": rel(open_),
        "high_pct": rel(high),
        "low_pct": rel(low),
        "today_amount_wan": round(amount * 1000.0 / 10000.0, 1)
        if amount is not None else None,
        "status": status,
        "status_label": status_label,
        "promoted": status == "promoted",
        "broken": status == "broken",
        "limit_down": status == "limit_down",
    }


def _summarize(items: list[dict]) -> dict:
    total = len(items)
    traded = [x for x in items if x.get("today_pct") is not None]
    pcts = [float(x["today_pct"]) for x in traded]
    opens = [float(x["open_pct"]) for x in traded if x.get("open_pct") is not None]
    n = len(pcts)
    red = sum(1 for p in pcts if p > 0)
    down = sum(1 for p in pcts if p < 0)
    flat = n - red - down
    promoted = sum(1 for x in items if x.get("status") == "promoted")
    broken = sum(1 for x in items if x.get("status") == "broken")
    limit_down = sum(1 for x in items if x.get("status") == "limit_down")
    big_drop = sum(1 for p in pcts if p <= -5.0)
    return {
        "total": total,
        "traded": n,
        "suspended": total - n,
        "avg_pct": round(sum(pcts) / n, 2) if n else None,
        "median_pct": round(statistics.median(pcts), 2) if n else None,
        "max_pct": round(max(pcts), 2) if n else None,
        "min_pct": round(min(pcts), 2) if n else None,
        "red_count": red,
        "red_rate": _rate(red, n),
        "down_count": down,
        "flat_count": flat,
        "avg_open_pct": round(sum(opens) / len(opens), 2) if opens else None,
        "promoted_count": promoted,
        "promotion_rate": _rate(promoted, total),
        "broken_count": broken,
        "broken_rate": _rate(broken, total),
        "limit_down_count": limit_down,
        "limit_down_rate": _rate(limit_down, total),
        "big_drop_count": big_drop,
        "big_drop_rate": _rate(big_drop, n),
    }


def _group_stats(items: list[dict], key_fn, labels: list[tuple[str, str]]) -> list[dict]:
    """按分组键聚合表现（只保留有样本的分组）。"""
    out: list[dict] = []
    for key, label in labels:
        bucket = [x for x in items if key_fn(x) == key]
        if not bucket:
            continue
        s = _summarize(bucket)
        out.append({
            "key": key,
            "label": label,
            "total": s["total"],
            "traded": s["traded"],
            "promoted_count": s["promoted_count"],
            "promotion_rate": s["promotion_rate"],
            "broken_count": s["broken_count"],
            "avg_pct": s["avg_pct"],
            "red_rate": s["red_rate"],
            "avg_open_pct": s["avg_open_pct"],
        })
    return out


def _breakdown(items: list[dict]) -> dict:
    """按昨日连板高度与昨日封板类型拆分赚钱效应（决定打首板还是接力、一字能否接）。"""
    def board_key(x: dict) -> str:
        b = int(x.get("yesterday_boards") or 1)
        return "1" if b <= 1 else ("2" if b == 2 else "3+")

    def type_key(x: dict) -> str:
        t = x.get("yesterday_type") or ""
        if t == "一字板":
            return "one_word"
        if t == "回封":
            return "resume"
        return "normal"

    return {
        "boards": _group_stats(items, board_key, [("1", "首板"), ("2", "2板"), ("3+", "3板+")]),
        "types": _group_stats(items, type_key,
                              [("one_word", "一字板"), ("resume", "回封"), ("normal", "普通封板")]),
    }


def _history_row(day: date, prev: date) -> dict:
    """历史某一交易日：昨日由本地日线封板近似，今日按本地日线算表现。"""
    prev_codes = market._sealed_codes_cached(prev.isoformat())
    names = market._name_map()
    rows = _today_rows(day)
    items: list[dict] = []
    for code in prev_codes:
        row = rows.get(code)
        if row is None:
            items.append({"today_pct": None})
            continue
        items.append(_eval(code, names.get(code, ""), row, 1))
    s = _summarize(items)
    return {
        "day": day.isoformat(),
        "prev_day": prev.isoformat(),
        "total": s["total"],
        "avg_pct": s["avg_pct"],
        "median_pct": s["median_pct"],
        "red_rate": s["red_rate"],
        "promoted_count": s["promoted_count"],
        "promotion_rate": s["promotion_rate"],
        "broken_count": s["broken_count"],
        "limit_down_count": s["limit_down_count"],
        "big_drop_count": s["big_drop_count"],
    }


def _history_point(day: date, prev: date, s: dict) -> dict:
    return {
        "day": day.isoformat(),
        "prev_day": prev.isoformat(),
        "total": s["total"],
        "avg_pct": s["avg_pct"],
        "median_pct": s["median_pct"],
        "red_rate": s["red_rate"],
        "promoted_count": s["promoted_count"],
        "promotion_rate": s["promotion_rate"],
        "broken_count": s["broken_count"],
        "limit_down_count": s["limit_down_count"],
        "big_drop_count": s["big_drop_count"],
    }


def track(day: date, history: int = 10, refresh: bool = False) -> dict:
    """目标交易日回看上一交易日涨停板在目标日的整体与个股表现。"""
    days = market.available_trading_days()
    if not days:
        return {"available": False, "note": "本地暂无日线数据，请先拉取", "items": [], "history": []}
    day_iso = day.isoformat()
    if day_iso not in days:
        earlier = [d for d in days if d <= day_iso]
        if not earlier:
            return {"available": False, "note": "本地没有该日期之前的行情数据", "items": [], "history": []}
        day_iso = earlier[-1]
    idx = days.index(day_iso)
    if idx == 0:
        return {
            "available": False, "date": day_iso, "prev_date": None,
            "note": "该日是本地最早交易日，没有上一交易日数据可供追踪",
            "summary": _summarize([]), "items": [], "history": [],
        }
    today = date.fromisoformat(day_iso)
    prev_iso = days[idx - 1]
    prev = date.fromisoformat(prev_iso)

    pool = limit_pools.pools(prev, refresh=refresh)
    zt = pool.get("limit_up") or []
    names = market._name_map()
    industries = market._load_industry()
    rows = _today_rows(today)

    items: list[dict] = []
    for raw in zt:
        ts_code = str(raw.get("ts_code") or "").strip()
        if "." not in ts_code:
            ts_code = limit_pools._to_ts_code(raw.get("code") or ts_code)
        code6 = limit_pools._code6(ts_code)
        name = raw.get("name") or names.get(ts_code, "")
        boards = int(raw.get("boards") or 1)
        row = rows.get(ts_code)
        base = {
            "code": code6,
            "ts_code": ts_code,
            "name": name,
            "industry": raw.get("industry") or industries.get(ts_code, ""),
            "yesterday_boards": boards,
            "yesterday_close": raw.get("close"),
            "yesterday_type": "一字板" if raw.get("one_word")
            else ("回封" if raw.get("t_word") or (raw.get("open_times") or 0) > 0 else "封板"),
            "yesterday_stat": raw.get("stat") or f"{boards}板",
        }
        if row is None:
            base.update({
                "today_close": None, "today_pct": None, "open_pct": None,
                "high_pct": None, "low_pct": None, "today_amount_wan": None,
                "status": "suspended", "status_label": "停牌/无数据",
                "promoted": False, "broken": False, "limit_down": False,
                "next_boards": None,
            })
        else:
            ev = _eval(ts_code, name, row, boards)
            ev.update(base)
            ev["yesterday_type"] = base["yesterday_type"]
            ev["next_boards"] = boards + 1 if ev["status"] == "promoted" else None
            items.append(ev)
            continue
        base["next_boards"] = None
        items.append(base)

    items.sort(key=lambda x: (
        -(x.get("yesterday_boards") or 0),
        -((x.get("today_pct") if x.get("today_pct") is not None else -999.0)),
    ))
    summary = _summarize(items)

    history_rows: list[dict] = []
    start = max(1, idx - max(1, history) + 1)
    for i in range(idx, start - 1, -1):
        t = date.fromisoformat(days[i])
        p = date.fromisoformat(days[i - 1])
        if i == idx:
            history_rows.append(_history_point(today, prev, summary))
        else:
            try:
                history_rows.append(_history_row(t, p))
            except Exception:
                continue

    src = pool.get("source") or "local_daily"
    note = (
        f"昨日（{prev_iso}）涨停板 {len(items)} 只追踪至 {day_iso} 收盘："
        "状态为晋级（今日收盘封板）/炸板（触板未封）/跌停/红盘/绿盘/平盘/停牌；"
        "均值与红盘率按有今日行情股票计算，晋级率、炸板率、跌停率分母为昨日涨停总数；"
        "历史序列按本地日线近似，全部为收盘后静态数据，非实时行情。"
    )
    return {
        "available": True,
        "date": day_iso,
        "prev_date": prev_iso,
        "source": src,
        "from_eastmoney": src == "eastmoney",
        "note": note,
        "summary": summary,
        "breakdown": _breakdown(items),
        "items": items,
        "history": history_rows,
    }
