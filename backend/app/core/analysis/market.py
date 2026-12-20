"""从本地日线衍生「涨停/连板」与「板块龙头」数据。

数据口径（务必让前端标注给用户）：
- 涨停识别：按板块涨跌幅阈值判断（主板 ≥9.8%、创业板/科创板 ≥19.8%、北交所 ≥29.8%），
  且当日收盘价 = 最高价（封板）。ST 股阈值 4.8%，按名称含 ST 判断。
- 没有逐笔与封单数据，"封单额"无法得到真实值，因此本模块不提供封单额，
  改用「成交额」作为热度参考，前端须明确标注。
- 连板数：往前追溯连续涨停的交易日天数（跳过的非交易日不算）。
- 板块龙头：按 Tushare stock_basic 的 industry 分类，取当日行业内涨幅居前个股；
  行业分类是本地缓存文件，不依赖高积分实时接口。
- 全部来源于本地已拉取的真实日线，不是实时行情，也不是模拟数据。

性能：整年日线按日期分组缓存到进程内，避免算连板时反复读取同一 parquet。
"""

from __future__ import annotations

from datetime import date, timedelta
from functools import lru_cache

import pandas as pd

from data.paths import data_dir
from data.service import DataService

from ..market_rules import is_limit_down as _is_limit_down
from ..market_rules import is_limit_up as _is_limit_up
from ..market_rules import is_sealed_limit_down as _is_sealed_limit_down
from ..market_rules import is_sealed_limit_up as _is_sealed_limit_up
from ..market_rules import limit_status as _limit_status
from ..market_rules import limit_threshold as _limit_threshold
from ..backtest.adjust import with_adjusted

INDUSTRY_FILE = "industry.csv"

# 分析只用到这些列，读整年时按需读取，避免加载无关列
# open/low/pre_close 供打板四池判定一字板、T字板、跌停炸板与涨跌停价
_DAY_COLS = ["trade_date", "ts_code", "pct_chg", "close", "high", "low", "open",
             "pre_close", "amount"]
_MIN_STOCKS_PER_DAY = 100  # 低于此数量的日期视为脏数据（拉数异常产生的周末单条）


def clear_cache() -> None:
    """清空日线缓存（拉取新数据后可手动调用，或重启服务自动失效）。"""
    _year_days.cache_clear()
    _sealed_codes_cached.cache_clear()
    _trading_days_cached.cache_clear()


@lru_cache(maxsize=4)
def _year_days(year: int) -> dict[str, pd.DataFrame]:
    """读取整年日线并按日期分组缓存。只读必要列，后续查某天为 O(1)。

    返回 {ISO日期: 当日 DataFrame}。缓存让连板回溯不再反复读大文件。
    """
    path = data_dir() / f"daily_{year}.parquet"
    empty = pd.DataFrame(columns=_DAY_COLS)
    if not path.exists():
        return {}
    try:
        df = pd.read_parquet(path, columns=_DAY_COLS)
    except Exception:
        return {}
    if df.empty:
        return {}
    df["_d"] = df["trade_date"].astype(str).str[:10]
    return {d: g.drop(columns=["_d"]).reset_index(drop=True)
            for d, g in df.groupby("_d", sort=False)}


def _load_industry() -> dict[str, str]:
    """读取本地行业分类缓存，返回 ts_code -> industry。"""
    path = data_dir() / INDUSTRY_FILE
    if not path.exists():
        return {}
    try:
        df = pd.read_csv(path, dtype=str)
    except Exception:
        return {}
    if "ts_code" not in df.columns or "industry" not in df.columns:
        return {}
    return dict(zip(df["ts_code"], df["industry"]))


def refresh_industry(token: str) -> int:
    """用 Tushare 刷新行业分类缓存（stock_basic 接口，普通积分可用）。

    返回写入的股票数；接口无权或异常时抛出异常，由调用方转成 HTTP 错误。
    """
    import tushare as ts

    if not token or not token.strip():
        raise ValueError("请先保存 Tushare Token")
    ts.set_token(token.strip())
    pro = ts.pro_api()
    df = pro.stock_basic(exchange="", list_status="L", fields="ts_code,name,industry")
    if df is None or df.empty:
        raise RuntimeError("行业分类拉取为空，请检查 token 权限")
    path = data_dir() / INDUSTRY_FILE
    tmp = path.with_suffix(".tmp")
    df[["ts_code", "name", "industry"]].to_csv(tmp, index=False)
    tmp.replace(path)
    return len(df)


def _name_map() -> dict[str, str]:
    """从行业缓存里取股票名称。"""
    path = data_dir() / INDUSTRY_FILE
    if not path.exists():
        return {}
    try:
        df = pd.read_csv(path, dtype=str)
    except Exception:
        return {}
    if "ts_code" not in df.columns or "name" not in df.columns:
        return {}
    return dict(zip(df["ts_code"], df["name"]))


def _day_frame(day: date) -> pd.DataFrame:
    """读取某日全市场日线（来自年度缓存）。"""
    cached = _year_days(day.year).get(day.isoformat())
    return cached.copy() if cached is not None else pd.DataFrame(columns=_DAY_COLS)


def _trading_days_around(day: date, lookback: int) -> list[date]:
    """取 day 往前 lookback 个自然日内、数据里真实存在的交易日（倒序，day 在前）。"""
    svc = DataService()  # 保留原有初始化语义（部分部署依赖其目录准备）
    start = day - timedelta(days=lookback)
    days: set[date] = set()
    for year in {start.year, day.year}:
        for raw, frame in _year_days(year).items():
            try:
                d = date.fromisoformat(raw)
            except ValueError:
                continue
            if start <= d <= day and len(frame) >= _MIN_STOCKS_PER_DAY:
                days.add(d)
    return sorted(days, reverse=True)


@lru_cache(maxsize=1)
def _trading_days_cached() -> tuple[str, ...]:
    days: set[str] = set()
    for year in range(2015, 2031):
        by_day = _year_days(year)
        for d, frame in by_day.items():
            if frame["ts_code"].nunique() >= _MIN_STOCKS_PER_DAY:
                days.add(d)
    return tuple(sorted(days))


def available_trading_days() -> list[str]:
    """返回本地已有的交易日（ISO 日期字符串，升序），过滤脏日期。

    结果缓存：默认日期请求每次都要用它，避免重复遍历所有年份。
    """
    return list(_trading_days_cached())


def _sealed_limit_codes(frame: pd.DataFrame, names: dict[str, str]) -> set[str]:
    """某日封板涨停股代码集合（与打板池/情绪面板同一价格口径）。"""
    if frame.empty:
        return set()
    if "pre_close" not in frame.columns:
        return set()
    out = set()
    for row in frame.itertuples(index=False):
        nm = names.get(row.ts_code, "")
        st = _limit_status(row.pre_close, row.high, row.low, row.close,
                           row.ts_code, nm)
        if st["sealed_up"]:
            out.add(row.ts_code)
    return out


@lru_cache(maxsize=128)
def _sealed_codes_cached(day_iso: str) -> frozenset[str]:
    """按日期缓存封板集合，连板回溯时历史日无需重复逐行计算。

    行业名称缓存（含 ST 标记）取模块内 _name_map，刷新行业后应调用 clear_cache。
    """
    from datetime import date as _date
    frame = _day_frame(_date.fromisoformat(day_iso))
    return frozenset(_sealed_limit_codes(frame, _name_map()))


def _streak_maps(day: date, sealed_codes) -> tuple[dict[str, int], dict[str, str]]:
    """对当日封板股往前数连续封板交易日，返回 (连板数, 首板日) 两个映射。"""
    days = [d for d in _trading_days_around(day, lookback=45) if d < day]
    board_map: dict[str, int] = {}
    first_day_map: dict[str, str] = {}
    if len(sealed_codes) and days:
        codes = set(sealed_codes)
        # 历史日的封板集合按日期缓存，重复请求直接命中
        history: dict[date, frozenset[str]] = {
            d: _sealed_codes_cached(d.isoformat()) for d in days
        }
        for code in codes:
            streak = 1  # 当日已涨停
            first = day
            for d in days:  # 从近到远
                if code in history.get(d, set()):
                    streak += 1
                    first = d
                else:
                    break
            board_map[code] = streak
            first_day_map[code] = first.isoformat()
    return board_map, first_day_map


def limitup_list(day: date, limit: int = 60) -> dict:
    """某日涨停/连板列表。

    返回 {
      "date", "count", "source": "local_daily",
      "note": 口径说明,
      "items": [{ts_code, name, industry, pct_chg, close, amount, boards, first_limit_day}]
    }
    """
    df = _day_frame(day)
    if df.empty:
        return {"date": day.isoformat(), "count": 0, "items": [],
                "source": "local_daily", "note": "该日无本地数据"}

    industries = _load_industry()
    names = _name_map()

    df = df.copy()
    df["name"] = df["ts_code"].map(names).fillna("")
    hit_flags, seal_flags = [], []
    for r in df.itertuples(index=False):
        nm = names.get(r.ts_code, "")
        if "pre_close" in df.columns:
            st = _limit_status(r.pre_close, r.high, r.low, r.close, r.ts_code, nm)
            hit_flags.append(st["touch_up"])
            seal_flags.append(st["sealed_up"])
        else:
            hit = bool(_is_limit_up(r.pct_chg, r.ts_code, nm))
            hit_flags.append(hit)
            seal_flags.append(hit and abs(float(r.close) - float(r.high)) < 0.005)
    df["limit_hit"] = hit_flags
    df["sealed"] = seal_flags
    up = df[df["sealed"]].copy()

    # 连板数：对每个涨停股，往前数连续涨停的交易日
    board_map, first_day_map = _streak_maps(day, up["ts_code"].tolist())

    up["boards"] = up["ts_code"].map(board_map).fillna(1).astype(int)
    up["first_limit_day"] = up["ts_code"].map(first_day_map).fillna(day.isoformat())
    up["industry"] = up["ts_code"].map(industries).fillna("")
    up = up.sort_values(["boards", "amount"], ascending=False)

    items = []
    for row in up.head(limit).itertuples():
        items.append({
            "ts_code": row.ts_code,
            "name": row.name,
            "industry": row.industry,
            "pct_chg": round(float(row.pct_chg), 2),
            "close": round(float(row.close), 2),
            "amount": round(float(row.amount) / 1000, 2),  # 千元 -> 万元
            "boards": int(row.boards),
            "first_limit_day": row.first_limit_day,
        })

    max_board = int(up["boards"].max()) if len(up) else 0
    hit_total = int(len(df[df["limit_hit"]]))
    broken = max(0, hit_total - int(len(up)))
    return {
        "date": day.isoformat(),
        "count": int(len(up)),
        "limit_up_total": hit_total,
        "broken_count": broken,
        "broken_rate": round(broken / hit_total * 100.0, 1) if hit_total else 0.0,
        "max_board": max_board,
        "source": "local_daily",
        "note": "基于本地真实日线计算；封板=涨幅达阈值且收盘=最高；炸板=触及涨停未封住；无逐笔数据，封单额以成交额代替；非实时行情",
        "items": items,
    }


def leaders_list(day: date, limit: int = 40) -> dict:
    """某日板块龙头：按行业聚合，附板块涨停/连板/5日强度与龙头。"""
    df = _day_frame(day)
    if df.empty:
        return {"date": day.isoformat(), "sectors": [], "source": "local_daily",
                "note": "该日无本地数据"}

    industries = _load_industry()
    names = _name_map()
    df = df.copy()
    df["industry"] = df["ts_code"].map(industries).fillna("")
    df["name"] = df["ts_code"].map(names).fillna("")
    df = df[df["industry"] != ""]  # 没有行业分类的股票不参与板块聚合

    # 当日封板/涨停股票集合（用于板块涨停家数、连板高度与龙头连板）
    sealed_codes: set[str] = set()
    hit_codes: set[str] = set()
    for row in df.itertuples(index=False):
        nm = names.get(row.ts_code, "")
        if "pre_close" in df.columns:
            st = _limit_status(row.pre_close, row.high, row.low, row.close,
                               row.ts_code, nm)
            touch, sealed = st["touch_up"], st["sealed_up"]
        else:
            touch = bool(_is_limit_up(row.pct_chg, row.ts_code, nm))
            sealed = touch and abs(float(row.close) - float(row.high)) < 0.005
        if touch:
            hit_codes.add(row.ts_code)
        if sealed:
            sealed_codes.add(row.ts_code)
    board_map, _ = _streak_maps(day, sealed_codes)

    # 近 5 个交易日行业强度：每天行业均涨幅排前 5 的次数（衡量持续热度）
    hot_counter: dict[str, int] = {}
    recent_days = sorted([d for d in _trading_days_around(day, lookback=30) if d <= day])[-5:]
    for d in recent_days:
        f = _day_frame(d)
        if f.empty or "pct_chg" not in f.columns:
            continue
        ind = f["ts_code"].map(industries).fillna("")
        tmp = pd.DataFrame({"industry": ind.values, "pct_chg": pd.to_numeric(f["pct_chg"], errors="coerce").values})
        tmp = tmp.dropna()
        if tmp.empty:
            continue
        grp = tmp.groupby("industry")["pct_chg"].agg(["mean", "count"])
        grp = grp[grp["count"] >= 3]
        for name_ind in grp["mean"].nlargest(5).index:
            hot_counter[name_ind] = hot_counter.get(name_ind, 0) + 1

    # 板块 5 日涨幅：相对 5 个交易日前的收盘（用本地日线，等权）
    base_map: dict[str, float] = {}
    days_before = sorted([d for d in _trading_days_around(day, lookback=30) if d < day])
    if len(days_before) >= 5:
        base_day = days_before[-5]
        bf = _day_frame(base_day)
        if not bf.empty and "close" in bf.columns:
            base_map = dict(zip(bf["ts_code"], pd.to_numeric(bf["close"], errors="coerce")))

    sectors = []
    for industry, group in df.groupby("industry"):
        if len(group) < 3:  # 样本太少的行业跳过
            continue
        top = group.nlargest(1, "pct_chg").iloc[0]
        codes = group["ts_code"].tolist()
        sealed_n = sum(1 for c in codes if c in sealed_codes)
        hit_n = sum(1 for c in codes if c in hit_codes)
        boards_max = max((board_map.get(c, 0) for c in codes), default=0)
        pct5_vals = []
        for c, close in zip(codes, pd.to_numeric(group["close"], errors="coerce")):
            base = base_map.get(c)
            if base and base > 0 and close == close and close > 0:
                pct5_vals.append((float(close) / float(base) - 1.0) * 100.0)
        pct5 = round(sum(pct5_vals) / len(pct5_vals), 2) if pct5_vals else None
        sectors.append({
            "industry": industry,
            "avg_pct_chg": round(float(group["pct_chg"].mean()), 2),
            "count": int(len(group)),
            "up": int((pd.to_numeric(group["pct_chg"], errors="coerce") > 0).sum()),
            "limit_up_count": int(hit_n),
            "sealed_count": int(sealed_n),
            "boards_max": int(boards_max),
            "pct_5d": pct5,
            "hot_days_5d": int(hot_counter.get(industry, 0)),
            "leader": {
                "ts_code": top["ts_code"],
                "name": top["name"],
                "pct_chg": round(float(top["pct_chg"]), 2),
                "close": round(float(top["close"]), 2),
                "amount": round(float(top["amount"]) / 1000, 2),
                "boards": int(board_map.get(top["ts_code"], 0)),
            },
        })
    sectors.sort(key=lambda s: s["avg_pct_chg"], reverse=True)

    return {
        "date": day.isoformat(),
        "count": len(sectors),
        "source": "local_daily",
        "note": "基于本地真实日线与 Tushare 行业分类计算；龙头=行业内当日涨幅第一（附连板数/板块涨停家数/5日强度）；行业均涨幅为近似；非实时行情",
        "sectors": sectors[:limit],
    }


def latest_quotes(codes: list[str], day: date | None = None) -> dict:
    """指定股票在最近数据日的收盘价与涨跌幅（供资金管理估值用）。

    只读本地日线，非实时行情。找不到的代码不返回，前端保留原值。
    """
    days = available_trading_days()
    target = day or (date.fromisoformat(days[-1]) if days else None)
    if target is None:
        return {"date": None, "source": "local_daily", "note": "本地暂无日线数据", "items": {}}
    frame = _day_frame(target)
    wanted = [c.strip() for c in (codes or []) if str(c).strip()]
    if frame.empty or not wanted:
        return {"date": target.isoformat(), "source": "local_daily",
                "note": "本地日线最新收盘价，非实时行情", "items": {}}
    names = _name_map()
    frame_codes = frame["ts_code"].astype(str).tolist()
    code_set = set(frame_codes)
    bare_map: dict[str, str] = {}
    for c in frame_codes:
        bare_map.setdefault(c.split(".")[0], c)
    # 兼容用户填裸代码（000001）与带交易所后缀（000001.SZ）；返回键沿用请求里的写法
    resolved: dict[str, str] = {}
    for w in wanted:
        if w in code_set:
            resolved[w] = w
        elif w.upper() in code_set:
            resolved[w] = w.upper()
        elif w in bare_map:
            resolved[w] = bare_map[w]
    if not resolved:
        return {
            "date": target.isoformat(),
            "source": "local_daily",
            "note": "本地日线最新收盘价，非实时行情",
            "items": {},
        }
    sub = frame[frame["ts_code"].astype(str).isin(set(resolved.values()))]
    ts_to_requested: dict[str, list[str]] = {}
    for req, ts in resolved.items():
        ts_to_requested.setdefault(ts, []).append(req)
    items: dict[str, dict] = {}
    for row in sub.itertuples():
        try:
            quote = {
                "close": round(float(row.close), 2),
                "pct_chg": round(float(row.pct_chg), 2),
                "name": names.get(row.ts_code, ""),
            }
        except (TypeError, ValueError):
            continue
        for req in ts_to_requested.get(str(row.ts_code), []):
            items[req] = dict(quote)
    return {
        "date": target.isoformat(),
        "source": "local_daily",
        "note": "本地日线最新收盘价，非实时行情",
        "items": items,
    }


def _resolve_codes(frame: pd.DataFrame, wanted: list[str]) -> dict[str, str]:
    """把请求代码（裸代码或带后缀）解析到日线里的 ts_code，返回 请求->ts_code。"""
    frame_codes = frame["ts_code"].astype(str).tolist()
    code_set = set(frame_codes)
    bare_map: dict[str, str] = {}
    for c in frame_codes:
        bare_map.setdefault(c.split(".")[0], c)
    resolved: dict[str, str] = {}
    for w in wanted:
        if w in code_set:
            resolved[w] = w
        elif w.upper() in code_set:
            resolved[w] = w.upper()
        elif w in bare_map:
            resolved[w] = bare_map[w]
    return resolved


def watch_quotes(codes: list[str], day: date | None = None) -> dict:
    """自选/持仓盘后体检：收盘、涨跌、MA20 偏离、20 日回撤、5 日涨幅与涨跌停状态。

    全部基于本地日线最近交易日计算（非实时）；MA20/回撤/5 日涨幅用复权价，
    展示的收盘价与涨跌幅用当日原始值。仅陈述事实，不构成买卖建议。
    """
    days = available_trading_days()
    if not days:
        return {"date": None, "source": "local_daily",
                "note": "本地暂无日线数据", "items": {}}
    if day is None:
        target = date.fromisoformat(days[-1])
    else:
        earlier = [d for d in days if d <= day.isoformat()]
        if not earlier:
            return {"date": None, "source": "local_daily",
                    "note": "该日期之前没有本地日线", "items": {}}
        target = date.fromisoformat(earlier[-1])
    wanted = [c.strip() for c in (codes or []) if str(c).strip()]
    if not wanted:
        return {"date": target.isoformat(), "source": "local_daily",
                "note": "需提供 codes", "items": {}}

    start = date.fromordinal(target.toordinal() - 70)
    try:
        frame = DataService().daily(start, target)
    except Exception:
        frame = pd.DataFrame()
    empty = {"date": target.isoformat(), "source": "local_daily",
             "note": "本地日线最近收盘口径，非实时行情；MA20/回撤用复权价计算", "items": {}}
    if frame.empty:
        return empty
    resolved = _resolve_codes(frame, wanted)
    if not resolved:
        return empty
    names = _name_map()
    ts_to_req: dict[str, list[str]] = {}
    for req, ts in resolved.items():
        ts_to_req.setdefault(ts, []).append(req)
    sub = frame[frame["ts_code"].astype(str).isin(set(resolved.values()))].copy()
    sub = with_adjusted(sub)
    sub["trade_date"] = pd.to_datetime(sub["trade_date"]).dt.date
    items: dict[str, dict] = {}
    for ts, g in sub.groupby("ts_code", sort=False):
        g = g.sort_values("trade_date").tail(25)
        if g.empty:
            continue
        last = g.iloc[-1]
        close = float(last["close"])
        try:
            pct = float(last["pct_chg"])
        except (TypeError, ValueError):
            pct = 0.0
        adj_close = g["adj_close"].astype(float).to_numpy()
        adj_high = g["adj_high"].astype(float).to_numpy()
        ma20 = float(adj_close[-20:].mean()) if len(adj_close) >= 20 else None
        vs_ma = ((adj_close[-1] / ma20 - 1.0) * 100.0) if ma20 else None
        high20 = float(adj_high[-20:].max()) if len(adj_high) else 0.0
        dd20 = ((high20 - adj_close[-1]) / high20 * 100.0) if high20 > 0 else 0.0
        pct5 = ((adj_close[-1] / adj_close[-6] - 1.0) * 100.0
                if len(adj_close) >= 6 else None)
        nm = names.get(ts, "")
        high = float(last["high"])
        low = float(last["low"])
        if _is_sealed_limit_up(pct, high, close, ts, nm):
            limit_status = "涨停封板"
        elif _is_limit_up(pct, ts, nm):
            limit_status = "涨停触板未封"
        elif _is_sealed_limit_down(pct, low, close, ts, nm):
            limit_status = "跌停封死"
        elif _is_limit_down(pct, ts, nm):
            limit_status = "跌停未封死"
        else:
            limit_status = ""
        signals: list[str] = []
        if limit_status:
            signals.append(limit_status)
        if vs_ma is not None and vs_ma < 0:
            signals.append(f"跌破MA20（{vs_ma:+.1f}%）")
        if dd20 >= 15.0:
            signals.append(f"距20日高点回撤{dd20:.1f}%")
        if pct5 is not None and pct5 >= 15.0:
            signals.append(f"5日涨幅{pct5:.1f}%")
        if pct5 is not None and pct5 <= -10.0:
            signals.append(f"5日跌幅{pct5:.1f}%")
        quote = {
            "close": round(float(close), 2),
            "pct_chg": round(float(pct), 2),
            "name": nm,
            "vs_ma20_pct": round(float(vs_ma), 2) if vs_ma is not None else None,
            "drawdown20_pct": round(float(dd20), 2),
            "pct_5d": round(float(pct5), 2) if pct5 is not None else None,
            "limit_status": limit_status,
            "signals": signals,
        }
        for req in ts_to_req.get(ts, []):
            items[req] = dict(quote)
    return {
        "date": target.isoformat(),
        "source": "local_daily",
        "note": "本地日线最近收盘口径，非实时行情；MA20/回撤/5日涨幅用复权价计算，仅陈述事实不构成建议",
        "items": items,
    }
