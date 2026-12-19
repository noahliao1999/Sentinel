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

INDUSTRY_FILE = "industry.csv"

# 分析只用到这些列，读整年时按需读取，避免加载无关列
_DAY_COLS = ["trade_date", "ts_code", "pct_chg", "close", "high", "amount"]
_MIN_STOCKS_PER_DAY = 100  # 低于此数量的日期视为脏数据（拉数异常产生的周末单条）


# 涨停阈值：按代码前缀区分板块
def _limit_threshold(ts_code: str, name: str = "") -> float:
    code = str(ts_code).split(".")[0]
    if "ST" in name.upper():
        return 4.8
    if code.startswith(("300", "301", "688", "689")):
        return 19.8
    if code.startswith(("8", "4", "92")):
        return 29.8
    return 9.8


def _is_limit_up(pct_chg: float, ts_code: str, name: str = "") -> bool:
    """涨停判断：涨幅达阈值，且收盘价等于最高价（封板）。"""
    try:
        pct = float(pct_chg)
    except (TypeError, ValueError):
        return False
    return pct >= _limit_threshold(ts_code, name)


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
    """某日封板涨停股代码集合。"""
    if frame.empty:
        return set()
    name_series = frame["ts_code"].map(names).fillna("")
    hit = [
        _is_limit_up(row.pct_chg, row.ts_code, name_map_val)
        and abs(row.close - row.high) < 0.005
        for row, name_map_val in zip(frame.itertuples(), name_series)
    ]
    return set(frame.loc[hit, "ts_code"])


@lru_cache(maxsize=128)
def _sealed_codes_cached(day_iso: str) -> frozenset[str]:
    """按日期缓存封板集合，连板回溯时历史日无需重复逐行计算。

    行业名称缓存（含 ST 标记）取模块内 _name_map，刷新行业后应调用 clear_cache。
    """
    from datetime import date as _date
    frame = _day_frame(_date.fromisoformat(day_iso))
    return frozenset(_sealed_limit_codes(frame, _name_map()))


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
    name_series = df["name"]
    df["limit_hit"] = [
        _is_limit_up(row.pct_chg, row.ts_code, nm)
        for row, nm in zip(df.itertuples(), name_series)
    ]
    df["sealed"] = (df["close"] - df["high"]).abs() < 0.005
    up = df[df["limit_hit"] & df["sealed"]].copy()

    # 连板数：对每个涨停股，往前数连续涨停的交易日
    days = [d for d in _trading_days_around(day, lookback=45) if d < day]
    board_map: dict[str, int] = {}
    first_day_map: dict[str, str] = {}
    if len(up) and days:
        codes = set(up["ts_code"])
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

    return {
        "date": day.isoformat(),
        "count": int(len(up)),
        "source": "local_daily",
        "note": "基于本地真实日线计算；无逐笔数据，封单额以成交额代替；非实时行情",
        "items": items,
    }


def leaders_list(day: date, limit: int = 40) -> dict:
    """某日板块龙头：按行业聚合，取行业内涨幅居前个股。"""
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

    sectors = []
    for industry, group in df.groupby("industry"):
        if len(group) < 3:  # 样本太少的行业跳过
            continue
        top = group.nlargest(1, "pct_chg").iloc[0]
        sectors.append({
            "industry": industry,
            "avg_pct_chg": round(float(group["pct_chg"].mean()), 2),
            "count": int(len(group)),
            "leader": {
                "ts_code": top["ts_code"],
                "name": top["name"],
                "pct_chg": round(float(top["pct_chg"]), 2),
                "close": round(float(top["close"]), 2),
                "amount": round(float(top["amount"]) / 1000, 2),
            },
        })
    sectors.sort(key=lambda s: s["avg_pct_chg"], reverse=True)

    return {
        "date": day.isoformat(),
        "count": len(sectors),
        "source": "local_daily",
        "note": "基于本地真实日线与 Tushare 行业分类计算；行业均涨幅为近似；非实时行情",
        "sectors": sectors[:limit],
    }
