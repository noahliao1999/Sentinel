"""打板四池：涨停板 / 涨停炸板 / 跌停板 / 跌停炸板。

数据口径（按优先级）：
1. 近期交易日：涨停池、炸板池、跌停池取自东方财富公开盘后榜单
   （含连板数 lbc、开板/回封次数 zbc/oc、首次/最后封板时间、封单额、涨停统计），
   再用本地日线叠加 一字板/T字板 判定；跌停炸板（盘中触及跌停但收盘未封死）
   东财没有对应榜单，由本地日线近似。
2. 历史日期（东财榜单不可回溯）或网络失败：四类池全部由本地日线近似，
   没有封单额/开板次数/封板时间，回封次数仅 T 字板近似记 1 次。

连板判定：
- 东方财富口径 lbc = 连续涨停封板天数（首板=1），zttj = 近 N 日涨停统计；
- 本地日线口径 = 往前逐日数"收盘封板"（收盘价=涨停价）的连续交易日数，炸板会打断连板。
"""

from __future__ import annotations

import json
from datetime import date
from functools import lru_cache
from pathlib import Path

import pandas as pd

from data.paths import data_dir

from ..market_rules import (is_limit_down, is_limit_up, limit_prices,
                            limit_prices_for_ratio, limit_ratio)
from . import market

_EM_URL = "https://push2ex.eastmoney.com/getTopic{name}"
_EM_UT = "7eea3edcaed734bea9cbfc24409ed989"
_EM_SPECS = {
    # key: (接口名, 排序字段, 池子说明)
    "zt": ("ZTPool", "fbt:asc"),
    "zb": ("ZBPool", "fbt:asc"),
    "dt": ("DTPool", "fund:asc"),
}
_MEM_CACHE: dict[str, dict] = {}


def _cache_dir() -> Path:
    d = data_dir() / "limit_pools"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _cache_file(day: date) -> Path:
    return _cache_dir() / f"{day.isoformat()}.json"


def _to_ts_code(code) -> str:
    c = str(code or "").strip()
    if "." in c:
        return c
    if c.startswith("6"):
        return f"{c}.SH"
    if c.startswith(("8", "4", "92")):
        return f"{c}.BJ"
    return f"{c}.SZ"


def _code6(ts_code) -> str:
    return str(ts_code or "").split(".")[0]


def _fmt_time(value) -> str:
    try:
        n = int(value)
    except (TypeError, ValueError):
        return ""
    if n <= 0:
        return ""
    s = f"{n:06d}"
    return f"{s[0:2]}:{s[2:4]}:{s[4:6]}"


def _wan(value) -> float | None:
    try:
        v = float(value)
    except (TypeError, ValueError):
        return None
    if v != v:
        return None
    return round(v / 10000.0, 1)


def _yi(value) -> float | None:
    try:
        v = float(value)
    except (TypeError, ValueError):
        return None
    if v != v:
        return None
    return round(v / 100000000.0, 2)


def _price(value) -> float | None:
    try:
        v = float(value) / 1000.0
    except (TypeError, ValueError):
        return None
    return round(v, 2) if v == v else None


def _r2(value) -> float | None:
    try:
        v = float(value)
    except (TypeError, ValueError):
        return None
    return round(v, 2) if v == v else None


def _empty_item(**extra) -> dict:
    item = {
        "code": "", "ts_code": "", "name": "", "industry": "",
        "close": None, "pct_chg": None, "amount_wan": None,
        "turnover_rate": None, "float_mv_yi": None,
        "limit_price": None, "fund_wan": None,
        "first_time": "", "last_time": "",
        "open_times": None, "boards": None, "days": None,
        "stat": "", "one_word": False, "t_word": False,
        "prev_boards": None, "prev_down_streak": None,
    }
    item.update(extra)
    return item


def _fetch_eastmoney(day: date) -> dict | None:
    """抓取东财三个池子（当日数据）；日期不可回溯/失败/格式异常返回 None。"""
    import requests

    want = day.strftime("%Y%m%d")
    out: dict[str, list] = {}
    for key, (ep, sort) in _EM_SPECS.items():
        resp = requests.get(
            _EM_URL.format(name=ep),
            params={
                "ut": _EM_UT, "dpt": "wz.ztzt", "Pageindex": 0,
                "pagesize": 500, "sort": sort, "date": want, "_": 1,
            },
            timeout=6,
            headers={"User-Agent": "Mozilla/5.0"},
        )
        payload = resp.json() or {}
        data = payload.get("data") or {}
        if str(data.get("qdate") or "") != want:
            return None  # 东财只保留近期榜单，历史日期返回最新交易日的数据
        out[key] = data.get("pool") or []
    return out


def _local_lookup(day: date) -> tuple[pd.DataFrame, dict[str, pd.Series]]:
    """本地当日行情（附 code6 索引）用于补全/近似计算。"""
    df = market._day_frame(day)
    if df.empty:
        return df, {}
    df = df.copy()
    names = market._name_map()
    industries = market._load_industry()
    df["code6"] = df["ts_code"].map(_code6)
    df["name"] = df["ts_code"].map(names).fillna("")
    df["industry"] = df["ts_code"].map(industries).fillna("")
    lookup = {row.code6: row for row in df.itertuples(index=False)}
    return df, lookup


def _flags(row) -> dict:
    """由本地日线算涨跌停价、封板/炸板、一字板/T字板。

    涨跌停幅度自适应：按板块规则取档（主板 ST 5%，主板 10%，创业/科创 20%，北交 30%）；
    若 ST 主板当日价格越出 5% 区间（部分 ST 实际按 10%，如退市整理期），改用 10%；
    仍越出档位价格（新股无涨跌幅等）则视为非涨跌停股票，不计入任何池。
    """
    ts_code = getattr(row, "ts_code", "")
    name = getattr(row, "name", "") or ""
    pre = getattr(row, "pre_close", None)
    try:
        open_ = float(row.open)
        high = float(row.high)
        low = float(row.low)
        close = float(row.close)
    except (TypeError, ValueError, AttributeError):
        return {}
    prices = limit_prices(pre, ts_code, name)
    if prices is None:
        pct = _r2(getattr(row, "pct_chg", None))
        up_touch = bool(is_limit_up(pct, ts_code, name))
        down_touch = bool(is_limit_down(pct, ts_code, name))
        up_sealed = up_touch and abs(close - high) < 0.005
        down_sealed = down_touch and abs(close - low) < 0.005
        one_word_up = up_sealed and abs(open_ - close) < 0.005 and abs(low - close) < 0.005
        one_word_down = down_sealed and abs(open_ - close) < 0.005 and abs(high - close) < 0.005
        t_word = up_sealed and abs(open_ - high) < 0.005 and low < high - 0.005
        return {
            "up_lim": None, "down_lim": None,
            "up_touch": up_touch, "up_sealed": up_sealed,
            "down_touch": down_touch, "down_sealed": down_sealed,
            "broken_up": up_touch and not up_sealed,
            "broken_down": down_touch and not down_sealed,
            "one_word_up": one_word_up, "one_word_down": one_word_down,
            "t_word": t_word,
        }
    up_lim, down_lim = prices
    ratio = limit_ratio(ts_code, name)
    if ratio == 0.05 and (high > up_lim + 0.005 or low < down_lim - 0.005):
        alt = limit_prices_for_ratio(pre, 0.10)
        if alt is not None:
            up_lim, down_lim = alt
    no_band = high > up_lim + 0.005 or low < down_lim - 0.005
    if no_band:
        up_touch = up_sealed = down_touch = down_sealed = False
    else:
        up_touch = abs(high - up_lim) < 0.005
        up_sealed = abs(close - up_lim) < 0.005
        down_touch = abs(low - down_lim) < 0.005
        down_sealed = abs(close - down_lim) < 0.005
    one_word_up = up_sealed and abs(open_ - up_lim) < 0.005 and abs(low - up_lim) < 0.005
    one_word_down = down_sealed and abs(open_ - down_lim) < 0.005 and abs(high - down_lim) < 0.005
    t_word = up_sealed and abs(open_ - up_lim) < 0.005 and low < up_lim - 0.005
    return {
        "up_lim": up_lim, "down_lim": down_lim,
        "up_touch": up_touch, "up_sealed": up_sealed,
        "down_touch": down_touch, "down_sealed": down_sealed,
        "broken_up": up_touch and not up_sealed,
        "broken_down": down_touch and not down_sealed,
        "one_word_up": one_word_up, "one_word_down": one_word_down,
        "t_word": t_word,
    }


@lru_cache(maxsize=128)
def _sealed_down_codes_cached(day_iso: str) -> frozenset[str]:
    """某日收盘封死跌停的代码集合（用于跌停连跌统计）。"""
    frame = market._day_frame(date.fromisoformat(day_iso))
    if frame.empty:
        return frozenset()
    names = market._name_map()
    codes = []
    for row in frame.itertuples(index=False):
        nm = names.get(row.ts_code, "")
        if not is_limit_down(getattr(row, "pct_chg", None), row.ts_code, nm):
            continue
        try:
            if abs(float(row.close) - float(row.low)) < 0.005:
                codes.append(row.ts_code)
        except (TypeError, ValueError):
            continue
    return frozenset(codes)


def _prior_streak(day: date, codes: list[str], down: bool = False) -> dict[str, int]:
    """往前数连续封板（涨停/跌停）的交易日数，用于炸板池的"昨日连板"与跌停炸板。"""
    days = [d for d in market._trading_days_around(day, lookback=45) if d < day]
    if not codes or not days:
        return {c: 0 for c in codes}
    if down:
        history = {d: _sealed_down_codes_cached(d.isoformat()) for d in days}
    else:
        history = {d: market._sealed_codes_cached(d.isoformat()) for d in days}
    out: dict[str, int] = {}
    for code in codes:
        n = 0
        for d in days:  # 从近到远
            if code in history.get(d, ()):
                n += 1
            else:
                break
        out[code] = n
    return out


def _from_eastmoney(day: date, zt: list[dict], zb: list[dict], dt: list[dict],
                    local_df: pd.DataFrame, lookup: dict[str, pd.Series]) -> dict:
    """把东财三个池子转成统一结构，并叠加本地日线判定的一字板/T字板。"""
    n_zt = len(zt)
    n_zb = len(zb)
    n_dt = len(dt)

    # 炸板池需要"昨日连板数"：用本地封板历史往前数
    zb_codes = [_to_ts_code(r.get("c")) for r in zb]
    zb_prev = _prior_streak(day, zb_codes)

    def enrich(item: dict, row, code6: str, em_name: str, em_ind: str):
        item["code"] = code6
        item["ts_code"] = _to_ts_code(code6)
        if row is not None:
            item["name"] = item["name"] or (getattr(row, "name", "") or em_name)
            item["industry"] = getattr(row, "industry", "") or em_ind
        else:
            item["name"] = item["name"] or em_name
            item["industry"] = item["industry"] or em_ind
        return item

    zt_items = []
    for r in zt:
        c6 = str(r.get("c") or "")
        code = _to_ts_code(c6)
        row = lookup.get(c6)
        fbt = _fmt_time(r.get("fbt"))
        lbt = _fmt_time(r.get("lbt"))
        zbc = int(r.get("zbc") or 0)
        lim = None
        one_word = False
        t_word = False
        if row is not None:
            fl = _flags(row)
            lim = fl.get("up_lim")
            one_word = bool(fl.get("one_word_up"))
            t_word = bool(fl.get("t_word"))
        if lim is None:
            # 本地无该票（如新股/数据缺失）：退回东财时间口径
            lim = _price(r.get("p"))
            one_word = (r.get("fbt") or 0) <= 92500 and zbc == 0
            t_word = (r.get("fbt") or 0) <= 92500 and zbc > 0
        zttj = r.get("zttj") or {}
        stat = ""
        if zttj.get("days"):
            stat = f"{int(zttj.get('days') or 0)}天{int(zttj.get('ct') or 0)}板"
        item = _empty_item(
            code=c6, ts_code=code,
            name=str(r.get("n") or ""), industry=str(r.get("hybk") or ""),
            close=_price(r.get("p")), pct_chg=_r2(r.get("zdp")),
            amount_wan=_wan(r.get("amount")), turnover_rate=_r2(r.get("hs")),
            float_mv_yi=_yi(r.get("ltsz")),
            limit_price=lim, fund_wan=_wan(r.get("fund")),
            first_time=fbt, last_time=lbt,
            open_times=zbc, boards=int(r.get("lbc") or 1), stat=stat,
            one_word=bool(one_word), t_word=bool(t_word),
        )
        zt_items.append(enrich(item, row, c6, str(r.get("n") or ""), str(r.get("hybk") or "")))

    zb_items = []
    for r in zb:
        c6 = str(r.get("c") or "")
        code = _to_ts_code(c6)
        row = lookup.get(c6)
        fbt = _fmt_time(r.get("fbt"))
        lim = _price(r.get("ztp"))
        if row is not None:
            fl = _flags(row)
            lim = lim or fl.get("up_lim")
        zttj = r.get("zttj") or {}
        stat = ""
        if zttj.get("days"):
            stat = f"{int(zttj.get('days') or 0)}天{int(zttj.get('ct') or 0)}板"
        item = _empty_item(
            code=c6, ts_code=code,
            name=str(r.get("n") or ""), industry=str(r.get("hybk") or ""),
            close=_price(r.get("p")), pct_chg=_r2(r.get("zdp")),
            amount_wan=_wan(r.get("amount")), turnover_rate=_r2(r.get("hs")),
            float_mv_yi=_yi(r.get("ltsz")),
            limit_price=lim, fund_wan=None,
            first_time=fbt, last_time="",
            open_times=int(r.get("zbc") or 0), boards=None,
            stat=stat, prev_boards=zb_prev.get(code, 0),
        )
        zb_items.append(enrich(item, row, c6, str(r.get("n") or ""), str(r.get("hybk") or "")))

    dt_items = []
    for r in dt:
        c6 = str(r.get("c") or "")
        code = _to_ts_code(c6)
        row = lookup.get(c6)
        oc = int(r.get("oc") or 0)
        lbt = _fmt_time(r.get("lbt"))
        lim = None
        one_word = False
        if row is not None:
            fl = _flags(row)
            lim = fl.get("down_lim")
            one_word = bool(fl.get("one_word_down"))
        if lim is None:
            lim = _price(r.get("p"))
            one_word = (r.get("lbt") or 0) <= 92500 and oc == 0
        item = _empty_item(
            code=c6, ts_code=code,
            name=str(r.get("n") or ""), industry=str(r.get("hybk") or ""),
            close=_price(r.get("p")), pct_chg=_r2(r.get("zdp")),
            amount_wan=_wan(r.get("amount")), turnover_rate=_r2(r.get("hs")),
            float_mv_yi=_yi(r.get("ltsz")),
            limit_price=lim, fund_wan=_wan(r.get("fund")),
            first_time="", last_time=lbt,
            open_times=oc, boards=None, days=int(r.get("days") or 1),
            one_word=bool(one_word),
        )
        dt_items.append(enrich(item, row, c6, str(r.get("n") or ""), str(r.get("hybk") or "")))

    # 跌停炸板：本地日线近似（盘中触及跌停价但收盘未封死）
    db_items = _local_broken_down(day, local_df, lookup)

    return {
        "limit_up": _sort_zt(zt_items),
        "broken_up": _sort_zb(zb_items),
        "limit_down": _sort_dt(dt_items),
        "broken_down": db_items,
    }


def _local_broken_down(day: date, df: pd.DataFrame, lookup: dict) -> list[dict]:
    if df.empty:
        return []
    names = market._name_map()
    items = []
    for row in df.itertuples(index=False):
        fl = _flags(row)
        # 地天板（触跌停后又封涨停）归入涨停板池，不重复计入跌停炸板
        if not fl.get("broken_down") or fl.get("up_sealed"):
            continue
        try:
            low = float(row.low)
            pre = float(row.pre_close)
        except (TypeError, ValueError):
            continue
        low_pct = round((low / pre - 1.0) * 100.0, 2) if pre > 0 else None
        item = _empty_item(
            code=_code6(row.ts_code), ts_code=row.ts_code,
            name=names.get(row.ts_code, "") or str(getattr(row, "name", "") or ""),
            industry=str(getattr(row, "industry", "") or ""),
            close=_r2(row.close), pct_chg=_r2(getattr(row, "pct_chg", None)),
            amount_wan=_wan(float(row.amount) * 1000.0) if getattr(row, "amount", None) is not None else None,
            limit_price=fl.get("down_lim"), low_pct=low_pct,
        )
        items.append(item)
    codes = [x["ts_code"] for x in items]
    prev = _prior_streak(day, codes, down=True)
    for x in items:
        x["prev_down_streak"] = prev.get(x["ts_code"], 0)
    items.sort(key=lambda x: (x.get("prev_down_streak") or 0, -(x.get("amount_wan") or 0)), reverse=True)
    return items


def _local_pools(day: date, df: pd.DataFrame, lookup: dict) -> dict:
    """历史日期/无网络时的本地日线近似四池。"""
    if df.empty:
        return {"limit_up": [], "broken_up": [], "limit_down": [], "broken_down": []}
    zt_raw, zb_raw, dt_raw = [], [], []
    for row in df.itertuples(index=False):
        fl = _flags(row)
        if not fl:
            continue
        nm = getattr(row, "name", "") or ""
        ind = getattr(row, "industry", "") or ""
        base = dict(
            code=_code6(row.ts_code), ts_code=row.ts_code,
            name=nm, industry=ind,
            close=_r2(row.close), pct_chg=_r2(getattr(row, "pct_chg", None)),
            amount_wan=_wan(float(row.amount) * 1000.0) if getattr(row, "amount", None) is not None else None,
        )
        if fl["up_sealed"]:
            zt_raw.append((row, fl, base))
        elif fl["broken_up"] and not fl["down_sealed"]:
            # 天地板（触涨停后封跌停）归入跌停板池
            zb_raw.append((row, fl, base))
        if fl["down_sealed"]:
            dt_raw.append((row, fl, base))
    # 跌停炸板（含封死跌停一起判断，避免重复）
    broken_down = _local_broken_down(day, df, lookup)

    zt_codes = [b["ts_code"] for _, _, b in zt_raw]
    board_map, first_map = market._streak_maps(day, zt_codes)
    zt_items = []
    for row, fl, b in zt_raw:
        code = b["ts_code"]
        boards = int(board_map.get(code, 1))
        one_word = bool(fl["one_word_up"])
        t_word = bool(fl["t_word"])
        open_times = 1 if t_word else None
        first_day = first_map.get(code, day.isoformat())
        zt_items.append(_empty_item(
            **b, limit_price=fl.get("up_lim"),
            open_times=open_times, boards=boards,
            one_word=one_word, t_word=t_word,
            stat=f"{boards}板",
            first_time="", last_time="",
        ))

    zb_codes = [b["ts_code"] for _, _, b in zb_raw]
    prev_map = _prior_streak(day, zb_codes)
    zb_items = []
    for row, fl, b in zb_raw:
        code = b["ts_code"]
        zb_items.append(_empty_item(
            **b, limit_price=fl.get("up_lim"),
            open_times=None, boards=None, prev_boards=prev_map.get(code, 0),
        ))

    dt_items = []
    for row, fl, b in dt_raw:
        dt_items.append(_empty_item(
            **b, limit_price=fl.get("down_lim"),
            open_times=None, days=1,
            one_word=bool(fl["one_word_down"]),
        ))
    # 连续跌停天数：往前数封死跌停
    dt_codes = [x["ts_code"] for x in dt_items]
    down_prev = _prior_streak(day, dt_codes, down=True)
    for x in dt_items:
        x["days"] = 1 + down_prev.get(x["ts_code"], 0)

    return {
        "limit_up": _sort_zt(zt_items),
        "broken_up": _sort_zb(zb_items),
        "limit_down": _sort_dt(dt_items),
        "broken_down": broken_down,
    }


def _sort_zt(items: list[dict]) -> list[dict]:
    items.sort(key=lambda x: (-(x.get("boards") or 0), -(x.get("fund_wan") or 0),
                              -(x.get("amount_wan") or 0)))
    return items


def _sort_zb(items: list[dict]) -> list[dict]:
    items.sort(key=lambda x: (-(x.get("open_times") or 0),
                              x.get("first_time") or "99:99:99",
                              -(x.get("amount_wan") or 0)))
    return items


def _sort_dt(items: list[dict]) -> list[dict]:
    items.sort(key=lambda x: (-(x.get("days") or 0), -(x.get("fund_wan") or 0),
                              -(x.get("amount_wan") or 0)))
    return items


def _pct(part: int, total: int) -> float:
    return round(part / total * 100.0, 1) if total else 0.0


def _summary(pools: dict) -> dict:
    zt = pools.get("limit_up") or []
    zb = pools.get("broken_up") or []
    dt = pools.get("limit_down") or []
    db = pools.get("broken_down") or []
    up_total = len(zt) + len(zb)
    down_total = len(dt) + len(db)
    one_word = sum(1 for x in zt if x.get("one_word"))
    resume = sum(1 for x in zt if (x.get("open_times") or 0) > 0)
    multi = sum(1 for x in zt if (x.get("boards") or 0) >= 2)
    dist = {"1": 0, "2": 0, "3+": 0}
    for x in zt:
        b = int(x.get("boards") or 0)
        if b <= 1:
            dist["1"] += 1
        elif b == 2:
            dist["2"] += 1
        else:
            dist["3+"] += 1
    max_board = max((int(x.get("boards") or 0) for x in zt), default=0)
    return {
        "limit_up": len(zt),
        "broken_up": len(zb),
        "limit_down": len(dt),
        "broken_down": len(db),
        "up_sealed_rate": _pct(len(zt), up_total),      # 涨停封板率 = 涨停 / (涨停+炸板)
        "down_sealed_rate": _pct(len(dt), down_total),  # 跌停封死率 = 跌停 / (跌停+跌停炸板)
        "one_word": one_word,
        "one_word_rate": _pct(one_word, len(zt)),
        "resume": resume,
        "resume_rate": _pct(resume, len(zt)),
        "multi_board": multi,
        "multi_board_rate": _pct(multi, len(zt)),
        "max_board": max_board,
        "board_dist": dist,
    }


def pools(day: date, refresh: bool = False) -> dict:
    """某日打板四池 + 汇总百分比。优先东财榜单，失败/历史日期走本地日线近似。"""
    day_iso = day.isoformat()
    if not refresh:
        mem = _MEM_CACHE.get(day_iso)
        if mem is not None:
            return mem
    local_df, lookup = _local_lookup(day)

    em = None
    if not refresh:
        # 磁盘缓存（仅缓存东财成功结果，历史日无需反复请求）
        try:
            f = _cache_file(day)
            if f.exists():
                cached = json.loads(f.read_text(encoding="utf-8"))
                if cached.get("source") == "eastmoney":
                    _MEM_CACHE[day_iso] = cached
                    return cached
        except Exception:
            pass
    try:
        em = _fetch_eastmoney(day)
    except Exception:
        em = None

    if em is not None:
        pool_data = _from_eastmoney(day, em["zt"], em["zb"], em["dt"], local_df, lookup)
        source = "eastmoney"
        note = ("涨停板/涨停炸板/跌停板来自东方财富盘后榜单（含连板数、开板/回封次数、封板时间、封单额）；"
                "跌停炸板由本地日线近似（盘中触及跌停价但收盘未封死）；"
                "连板=连续涨停封板天数（炸板打断）；非实时行情。")
    else:
        pool_data = _local_pools(day, local_df, lookup)
        source = "local_daily"
        note = ("该日东财榜单不可回溯，四池均由本地日线近似：封板=收盘价等于涨/跌停价，"
                "炸板=最高/最低价触及涨/跌停价但收盘未封死；一字板=开盘/最高/最低/收盘均为涨停价；"
                "日线无逐笔数据，开板/回封次数无法统计（仅 T 字板近似记回封1次），无封单额与封板时间；"
                "连板=往前逐日连续收盘封板天数。")

    result = {
        "date": day_iso,
        "source": source,
        "from_eastmoney": em is not None,
        "note": note,
        "summary": _summary(pool_data),
        "limit_up": pool_data["limit_up"],
        "broken_up": pool_data["broken_up"],
        "limit_down": pool_data["limit_down"],
        "broken_down": pool_data["broken_down"],
    }
    _MEM_CACHE[day_iso] = result
    if em is not None:
        try:
            _cache_file(day).write_text(json.dumps(result, ensure_ascii=False), encoding="utf-8")
        except Exception:
            pass
    return result
