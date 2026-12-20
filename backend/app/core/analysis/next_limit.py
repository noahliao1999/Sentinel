"""个股详情 + 次日涨停经验概率（全部来自本地真实日线，非实时、非模拟）。

概率口径（务必让前端原样展示给用户）：
- 样本：目标日之前每个「收盘封在涨停价」的个股-交易日，标签 = 该股下一个交易日
  是否同样收盘封涨停。目标日当天的结局未知，不作为样本（防未来函数）。
- 分层因子只用目标日收盘时已知的信息：连板高度、封板形态（一字/T字/普通）、
  量能（当日成交额 / 前 5 日均额）。三者都经真实样本验证有明确区分度。
  市场情绪（当日封板家数）实测区分度很弱，刻意不纳入主模型，避免过拟合。
- 概率 = 层次回退的条件频率：优先「连板×形态×量能」同档样本，不足则逐级放宽到
  「连板×形态」→「连板」→ 全样本基准；并用基准做贝叶斯平滑，小样本不会虚高。
- 输出样本数、原始命中率、平滑概率、Wilson 95% 置信区间、样本不足提示；
  这是历史经验频率，不是预测，更不构成投资建议。

口径与 market_rules.limit_status 一致（真实涨停价判定，ST/板块自适应），
本模块用向量化实现以便对全市场历史样本批量计算，并有测试逐行比对一致性。
"""

from __future__ import annotations

from datetime import date, timedelta
from functools import lru_cache
from math import sqrt

import numpy as np
import pandas as pd

from data.service import DataService

from ..market_rules import limit_status  # noqa: F401  供测试比对口径
from . import market

MIN_SAMPLES = 20       # 命中该层所需最少样本，不足则回退更粗的一层
PRIOR_ALPHA = 15.0     # 贝叶斯平滑强度：向全样本基准收缩的伪样本数
WARN_SAMPLES = 60      # 最终样本低于此值提示「样本偏少」
EPS = 1e-9


def _round2(x: np.ndarray) -> np.ndarray:
    """四舍五入到分（Decimal ROUND_HALF_UP 的向量化等价）。"""
    return np.floor(x * 100.0 + 0.5 + EPS) / 100.0


def _ratio(code: np.ndarray, name: np.ndarray) -> np.ndarray:
    """涨跌停幅度：创业/科创 20%、北交 30%、主板 ST 5%、主板 10%。"""
    c = pd.Series(code).astype(str)
    s = pd.Series(name).fillna("").astype(str).str.upper()
    r = np.full(len(c), 0.10)
    r[c.str.startswith(("300", "301", "688", "689")).to_numpy()] = 0.20
    r[c.str.startswith(("8", "4", "92")).to_numpy()] = 0.30
    st_main = s.str.contains("ST").to_numpy() & ~(
        c.str.startswith(("300", "301", "688", "689", "8", "4", "92")).to_numpy()
    )
    r[st_main] = 0.05
    return r


def _flags(df: pd.DataFrame, names: dict[str, str]) -> dict[str, np.ndarray]:
    """向量化算真实涨跌停价与封板/炸板/形态标记，口径对齐 limit_status。"""
    code = df["ts_code"].astype(str).to_numpy()
    name = np.array([names.get(c, "") for c in code], dtype=object)
    pc = pd.to_numeric(df["pre_close"], errors="coerce").to_numpy(dtype=float)
    op = pd.to_numeric(df["open"], errors="coerce").to_numpy(dtype=float)
    hi = pd.to_numeric(df["high"], errors="coerce").to_numpy(dtype=float)
    lo = pd.to_numeric(df["low"], errors="coerce").to_numpy(dtype=float)
    cl = pd.to_numeric(df["close"], errors="coerce").to_numpy(dtype=float)

    ratio = _ratio(code, name)
    up = _round2(pc * (1.0 + ratio))
    down = _round2(pc * (1.0 - ratio))
    # 主板 ST 价格越出 5% 档 → 该股实际按 10% 交易（与 limit_status 一致）
    c = pd.Series(code).astype(str)
    st_main = pd.Series(name).str.upper().str.contains("ST").to_numpy() & ~(
        c.str.startswith(("300", "301", "688", "689", "8", "4", "92")).to_numpy()
    )
    alt = st_main & ((hi > up + 0.005) | (lo < down - 0.005))
    if alt.any():
        up = np.where(alt, _round2(pc * 1.10), up)
        down = np.where(alt, _round2(pc * 0.90), down)
    valid = (~np.isnan(pc)) & (pc > 0) & (
        ~((hi > up + 0.005) | (lo < down - 0.005))
    )
    touch_up = valid & (np.abs(hi - up) < 0.005)
    sealed_up = touch_up & (np.abs(cl - up) < 0.005)
    touch_down = valid & (np.abs(lo - down) < 0.005)
    sealed_down = touch_down & (np.abs(cl - down) < 0.005)
    # 一字：开/高/低/收都在涨停价；T字：开盘=最高=涨停价但盘中有下探
    one_word = sealed_up & (np.abs(op - up) < 0.005) & (np.abs(lo - up) < 0.005)
    t_word = sealed_up & (np.abs(op - hi) < 0.005) & (hi - lo > 0.005)
    return {
        "up_lim": up, "touch_up": touch_up, "sealed_up": sealed_up,
        "down_lim": down, "touch_down": touch_down, "sealed_down": sealed_down,
        "one_word": one_word, "t_word": t_word,
    }


def _wilson(hits: int, n: int, z: float = 1.96) -> tuple[float, float]:
    """二项比例 Wilson 95% 置信区间（%）。"""
    if n <= 0:
        return 0.0, 100.0
    p = hits / n
    d = 1.0 + z * z / n
    center = (p + z * z / (2 * n)) / d
    margin = z * sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return round(max(0.0, center - margin) * 100, 1), round(
        min(1.0, center + margin) * 100, 1
    )


def _board_bucket(n: int) -> str:
    return "首板" if n <= 1 else ("2板" if n == 2 else "3板+")


def _shape(one_word: bool, t_word: bool) -> str:
    return "一字" if one_word else ("T字" if t_word else "普通")


def _vol_bucket(ratio: float | None) -> str:
    if ratio is None or ratio != ratio:
        return "未知"
    return "缩量" if ratio < 0.8 else ("温和" if ratio < 2.0 else "放量")


@lru_cache(maxsize=8)
def _table(target_iso: str, lookback_days: int) -> pd.DataFrame:
    """目标日之前的全市场特征表（含次日封板标签），按 (目标日, 回溯天数) 缓存。

    只读取到目标日为止，因此每一行样本的「下一天」都 <= 目标日且已知。
    """
    target = date.fromisoformat(target_iso)
    start = target - timedelta(days=max(30, int(lookback_days * 1.7)))
    raw = DataService().daily(start, target)
    if raw.empty or "pre_close" not in raw.columns:
        return pd.DataFrame()
    df = raw.sort_values(["ts_code", "trade_date"], kind="mergesort").reset_index(drop=True)
    df["trade_date"] = df["trade_date"].astype(str).str[:10]
    names = market._name_map()

    fl = _flags(df, names)
    for k, v in fl.items():
        df[k] = v

    g = df.groupby("ts_code", sort=False)
    df["boards"] = g["sealed_up"].transform(
        lambda s: s.groupby((~s).cumsum(), sort=False).cumsum().astype(int)
    )
    df["next_sealed"] = g["sealed_up"].shift(-1)
    prev_amt5 = g["amount"].transform(
        lambda s: pd.to_numeric(s, errors="coerce").rolling(5, min_periods=3).mean().shift(1)
    )
    df["vol_ratio"] = pd.to_numeric(df["amount"], errors="coerce") / prev_amt5
    df["pct_chg"] = pd.to_numeric(df["pct_chg"], errors="coerce")
    return df


def _history_bars(df: pd.DataFrame, code: str, bars: int) -> list[dict]:
    sub = df[df["ts_code"] == code].tail(bars)
    out = []
    for r in sub.itertuples(index=False):
        sealed = bool(getattr(r, "sealed_up", False))
        touch = bool(getattr(r, "touch_up", False))
        down = bool(getattr(r, "sealed_down", False))
        if sealed:
            state = "涨停封板"
        elif touch:
            state = "触板未封"
        elif down:
            state = "跌停封死"
        else:
            state = ""
        pct = getattr(r, "pct_chg", None)
        vr = getattr(r, "vol_ratio", None)
        amt = getattr(r, "amount", None)
        out.append({
            "day": r.trade_date,
            "open": round(float(r.open), 2),
            "high": round(float(r.high), 2),
            "low": round(float(r.low), 2),
            "close": round(float(r.close), 2),
            "pct_chg": round(float(pct), 2) if pct is not None and pct == pct else None,
            "amount_wan": round(float(amt) / 1000.0, 1) if amt is not None else None,  # 千元 -> 万元
            "vol_ratio": round(float(vr), 2) if vr is not None and vr == vr else None,
            "boards": int(getattr(r, "boards", 0)),
            "state": state,
            "one_word": bool(getattr(r, "one_word", False)),
            "t_word": bool(getattr(r, "t_word", False)),
        })
    return out


def _stats(df: pd.DataFrame, code: str) -> dict:
    sub = df[df["ts_code"] == code]
    if sub.empty:
        return {}
    pct = sub["pct_chg"].dropna().to_numpy(dtype=float)
    def window_pct(n: int) -> float | None:
        if len(pct) < n:
            return None
        v = float(np.prod(1.0 + pct[-n:] / 100.0) - 1.0) * 100.0
        return round(v, 2)
    tail = sub.tail(20)
    close = pd.to_numeric(tail["close"], errors="coerce").dropna()
    ma20 = float(close.mean()) if len(close) >= 20 else None
    last = float(close.iloc[-1]) if len(close) else None
    vr = tail["vol_ratio"].dropna()
    return {
        "pct_5d": window_pct(5),
        "pct_10d": window_pct(10),
        "pct_20d": window_pct(20),
        "limitup_20d": int(tail["sealed_up"].sum()),
        "broken_20d": int((tail["touch_up"] & ~tail["sealed_up"]).sum()),
        "max_boards_20d": int(tail["boards"].max()) if len(tail) else 0,
        "avg_vol_ratio_20d": round(float(vr.mean()), 2) if len(vr) else None,
        "last_close": last,
        "ma20": round(ma20, 2) if ma20 else None,
        "vs_ma20_pct": round((last / ma20 - 1) * 100, 2) if ma20 and last else None,
    }


def _factor_row(sub: pd.DataFrame, label: str, value: str) -> dict:
    n = int(len(sub))
    hits = int(sub["next_sealed"].sum()) if n else 0
    rate = round(hits / n * 100, 1) if n else 0.0
    return {
        "name": label, "value": value, "samples": n, "rate_pct": rate,
        "hits": hits,
    }


def _sample_frame(df: pd.DataFrame, target_iso: str) -> pd.DataFrame:
    """目标日之前、次日结局已知的封板样本，并派生连板/形态/量能分档列。"""
    samples = df[df["sealed_up"] & df["next_sealed"].notna()
                 & (df["trade_date"] < target_iso)].copy()
    if samples.empty:
        return samples
    samples["y"] = samples["next_sealed"].astype(bool)
    samples["board"] = samples["boards"].map(_board_bucket)
    samples["shape"] = [
        _shape(bool(o), bool(t)) for o, t in zip(samples["one_word"], samples["t_word"])
    ]
    samples["vol"] = samples["vol_ratio"].map(_vol_bucket)
    return samples


def _bucket_counts(samples: pd.DataFrame) -> dict[tuple[str, str, str], list[int]]:
    """(连板档, 形态, 量能) → [样本数, 命中数]，一次遍历供单只/批量共用。"""
    counts: dict[tuple[str, str, str], list[int]] = {}
    for b, s, v, y in zip(samples["board"], samples["shape"],
                          samples["vol"], samples["y"]):
        k = (b, s, v)
        cell = counts.get(k)
        if cell is None:
            counts[k] = [1, int(bool(y))]
        else:
            cell[0] += 1
            cell[1] += int(bool(y))
    return counts


def _pick_level(counts, bk: str, shape: str, vol: str) -> tuple[str, int, int]:
    """三层条件逐级放宽，取第一个样本充足者；返回 (口径名, 样本数, 命中数)。"""
    def agg(pred) -> tuple[int, int]:
        n = hits = 0
        for (b, s, v), (cn, ch) in counts.items():
            if pred(b, s, v):
                n += cn
                hits += ch
        return n, hits

    plans = [
        ("连板高度×封板形态×量能", agg(lambda b, s, v: b == bk and s == shape and v == vol)),
        ("连板高度×封板形态", agg(lambda b, s, v: b == bk and s == shape)),
        ("连板高度", agg(lambda b, s, v: b == bk)),
        ("全市场基准", (sum(c[0] for c in counts.values()),
                     sum(c[1] for c in counts.values()))),
    ]
    level, (n, hits) = next(((lv, v) for lv, v in plans if v[0] >= MIN_SAMPLES),
                            plans[-1])
    return level, n, hits


def _factor_from_counts(counts, pred, label: str, value: str) -> dict:
    n = hits = 0
    for (b, s, v), (cn, ch) in counts.items():
        if pred(b, s, v):
            n += cn
            hits += ch
    return {
        "name": label, "value": value, "samples": n,
        "rate_pct": round(hits / n * 100, 1) if n else 0.0, "hits": hits,
    }


def _odds_from_counts(counts, base: float, total_samples: int,
                      boards: int, shape: str, vol: str, vr: float | None) -> dict:
    bk = _board_bucket(boards)
    level, n, hits = _pick_level(counts, bk, shape, vol)
    raw_pct = round(hits / n * 100, 1) if n else 0.0
    # 贝叶斯平滑：向基准收缩，小样本不虚高
    prob = (hits + PRIOR_ALPHA * base) / (n + PRIOR_ALPHA) if n else base
    lo, hi = _wilson(hits, n)
    base_pct = round(base * 100, 1)
    factor_rows = [
        _factor_from_counts(counts, lambda b, s, v: b == bk, "连板高度", bk),
        _factor_from_counts(counts, lambda b, s, v: s == shape, "封板形态", shape),
        _factor_from_counts(counts, lambda b, s, v: v == vol, "量能", vol),
    ]
    notes = [
        f"基于目标日之前 {total_samples} 个真实封板样本：全市场次日封板率 {base_pct}%。",
        f"该股特征为 {bk} / {shape} / {vol}（量比 {vr:.2f}）" if vr is not None
        else f"该股特征为 {bk} / {shape} / {vol}。",
        f"采用「{level}」口径，样本 {n} 例，原始命中率 {raw_pct}%，"
        f"平滑后 {prob * 100:.1f}%（Wilson 95% 区间 {lo}%–{hi}%）。",
        "均为收盘后静态统计，是历史经验频率而非对下一个交易日的预测，不构成投资建议。",
    ]
    return {
        "available": True,
        "prob_pct": round(prob * 100, 1),
        "raw_rate_pct": raw_pct,
        "base_rate_pct": base_pct,
        "sample_count": n,
        "total_samples": total_samples,
        "level": level,
        "ci_low_pct": lo,
        "ci_high_pct": hi,
        "sample_warning": n < WARN_SAMPLES,
        "factors": factor_rows,
        "features": {
            "boards": boards, "board_bucket": bk, "shape": shape,
            "vol_ratio": round(vr, 2) if vr is not None else None, "vol_bucket": vol,
        },
        "note": " ".join(notes),
    }


def _odds(df: pd.DataFrame, code: str, target_iso: str) -> dict:
    # 样本只包含目标日之前、且次日结局已知的封板股
    samples = _sample_frame(df, target_iso)
    if samples.empty:
        return {"available": False, "note": "目标日之前没有可用于统计的历史封板样本"}
    cur = df[(df["ts_code"] == code) & (df["trade_date"] == target_iso)]
    if cur.empty:
        return {"available": False, "note": "该股在目标日无本地行情，无法计算概率"}
    row = cur.iloc[0]
    boards = int(row["boards"])
    shape = _shape(bool(row["one_word"]), bool(row["t_word"]))
    vr = float(row["vol_ratio"]) if row["vol_ratio"] == row["vol_ratio"] else None
    vol = _vol_bucket(vr)
    return _odds_from_counts(_bucket_counts(samples), float(samples["y"].mean()),
                             int(len(samples)), boards, shape, vol, vr)


def odds_batch(df: pd.DataFrame, codes: list[str], target_iso: str) -> dict[str, dict]:
    """批量版次日涨停经验概率：样本与分档只算一次，口径与 _odds 完全一致。

    打板池一次要算几十只，逐只调用 _odds 会重复做样本筛选与分档映射；
    这里一次构建计数表再按股查表，结果与 _odds 相同。
    """
    samples = _sample_frame(df, target_iso)
    if samples.empty:
        return {c: {"available": False,
                    "note": "目标日之前没有可用于统计的历史封板样本"} for c in codes}
    base = float(samples["y"].mean())
    total = int(len(samples))
    counts = _bucket_counts(samples)
    cur = df[(df["trade_date"] == target_iso) & df["ts_code"].isin(set(codes))]
    rows = {str(r["ts_code"]): r for _, r in cur.iterrows()}
    out: dict[str, dict] = {}
    for code in codes:
        row = rows.get(code)
        if row is None:
            out[code] = {"available": False, "note": "该股在目标日无本地行情，无法计算概率"}
            continue
        boards = int(row["boards"])
        shape = _shape(bool(row["one_word"]), bool(row["t_word"]))
        vr = float(row["vol_ratio"]) if row["vol_ratio"] == row["vol_ratio"] else None
        vol = _vol_bucket(vr)
        out[code] = _odds_from_counts(counts, base, total, boards, shape, vol, vr)
    return out


def detail(code: str, day: date, lookback_days: int = 420, bars: int = 30) -> dict:
    """个股详情：基本信息 + 近期真实日线 + 统计 + 次日涨停经验概率。"""
    target_iso = day.isoformat()
    df = _table(target_iso, lookback_days)
    if df.empty:
        return {"code": code, "date": target_iso, "available": False,
                "note": "本地暂无日线数据"}
    # 兼容裸代码 000001 与 ts_code 000001.SZ
    ts = code if "." in code else next(
        (c for c in df["ts_code"].unique() if str(c).split(".")[0] == code), code
    )
    sub = df[df["ts_code"] == ts]
    if sub.empty:
        return {"code": code, "date": target_iso, "available": False,
                "note": "该股在目标日附近无本地行情"}
    names = market._name_map()
    industries = market._load_industry()
    cur = sub[sub["trade_date"] == target_iso]
    if cur.empty:
        return {"code": ts, "date": target_iso, "available": False,
                "note": "该股在目标日无行情（可能停牌）"}
    r = cur.iloc[0]
    stats = _stats(df, ts)
    return {
        "code": ts,
        "name": names.get(ts, ""),
        "industry": industries.get(ts, ""),
        "date": target_iso,
        "available": True,
        "source": "local_daily",
        "note": ("全部基于本地真实日线，非实时行情；封板=收盘价触及当日真实涨停价，"
                 "连板=连续封板天数（炸板打断）；概率为历史经验频率，非预测。"),
        "quote": {
            "close": round(float(r["close"]), 2),
            "pct_chg": round(float(r["pct_chg"]), 2) if r["pct_chg"] == r["pct_chg"] else None,
            "amount_wan": round(float(r["amount"]) / 1000.0, 1),
            "vol_ratio": round(float(r["vol_ratio"]), 2) if r["vol_ratio"] == r["vol_ratio"] else None,
            "boards": int(r["boards"]),
            "one_word": bool(r["one_word"]),
            "t_word": bool(r["t_word"]),
            "sealed_up": bool(r["sealed_up"]),
        },
        "stats": stats,
        "bars": _history_bars(df, ts, bars),
        "odds": _odds(df, ts, target_iso),
        "factors": _three_factors(ts, target_iso, lookback_days),
        "pool_detail": _pool_detail(ts, day),
    }


def _pool_detail(ts: str, target: date) -> dict:
    """该股在目标日打板四池榜单中的细节字段（东财榜单，本地无对应日线字段）。

    列表页为了紧凑移除了封板时间/封单额/成交额/涨停统计等列，统一放到详情页。
    复用 limit_pools 的缓存，失败时降级为空，不影响详情主体。
    """
    empty = {"available": False, "pool": "", "note": "该日无对应榜单记录"}
    try:
        from .limit_pools import pools
        snap = pools(target)
    except Exception:
        return {**empty, "note": "榜单数据暂不可用"}
    code6 = ts.split(".")[0]
    labels = {
        "limit_up": "涨停板", "broken_up": "涨停炸板",
        "limit_down": "跌停板", "broken_down": "跌停炸板",
    }
    for key, label in labels.items():
        for item in snap.get(key) or []:
            if str(item.get("ts_code") or "").split(".")[0] != code6:
                continue
            fund = item.get("fund_wan")
            mv = item.get("float_mv_yi")
            ratio = None
            try:
                if fund is not None and mv:
                    ratio = round(float(fund) / (float(mv) * 10000.0) * 100.0, 2)
            except (TypeError, ValueError, ZeroDivisionError):
                ratio = None
            return {
                "available": True,
                "pool": label,
                "first_time": item.get("first_time") or "",
                "last_time": item.get("last_time") or "",
                "fund_wan": fund,
                "fund_ratio_pct": ratio,
                "float_mv_yi": mv,
                "amount_wan": item.get("amount_wan"),
                "stat": item.get("stat") or "",
                "turnover_rate": item.get("turnover_rate"),
                "open_times": item.get("open_times"),
                "boards": item.get("boards"),
                "days": item.get("days"),
                "source": snap.get("source", ""),
                "note": ("来自东方财富盘后榜单" if snap.get("from_eastmoney")
                         else "本地日线近似：无封板时间与封单额"),
            }
    return empty


def _three_factors(ts: str, target_iso: str, lookback_days: int) -> dict:
    """资金/技术/情绪三维参考分（延迟导入，避免与分析模块循环引用）。"""
    try:
        from .stock_factors import analyze
        return analyze(ts, date.fromisoformat(target_iso), lookback_days=lookback_days)
    except Exception:
        # 三维分析失败不影响详情主体与概率
        return {"available": False, "note": "三维分析暂不可用"}
