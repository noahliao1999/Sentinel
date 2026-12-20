"""个股次日涨幅分布：下跌 / 0-3% / 3-5% / 5-7% / 7-9% / 9%+未封 / 封板。

用途：详情页从「资金面 / 技术面 / 情绪面」三个视角重新分析同一只票。
- 选择某个维度后，用与该股在该维度「同档」的历史样本统计次日涨幅分布，
  并与全样本基准对比；这样能直观看出该维度的区分度（例如 3板+ 同档封板率 46.7%，
  而放量同档只有 2.4%）。
- 全部基于目标日之前的历史样本；次日涨幅来自样本行的下一天（<= 目标日），
  目标日自身结局不进入样本，严格防未来函数。
- 涨跌停口径复用 next_limit._table 的统一判定（sealed_up），封板单列一档，
  与其它涨幅区间互斥。
- 这是历史经验频率，不是预测，不构成投资建议。
"""

from __future__ import annotations

from functools import lru_cache
from math import sqrt

import numpy as np
import pandas as pd

from . import next_limit

BUCKETS = ["下跌", "0-3%", "3-5%", "5-7%", "7-9%", "9%+未封", "封板"]
DIMENSIONS = ("all", "fund", "tech", "emotion")
DIM_LABELS = {
    "all": "全样本基准", "fund": "资金面", "tech": "技术面", "emotion": "情绪面",
}
SAMPLE_WARN = 60


@lru_cache(maxsize=2)
def _sample_frame(target_iso: str, lookback_days: int) -> pd.DataFrame:
    """目标日之前的历史样本表（含次日涨幅、量比、5日动能、连板高度）。

    只保留必要列以控制内存；按 (目标日, 回溯天数) 缓存。
    """
    df = next_limit._table(target_iso, lookback_days)
    cols = [c for c in (
        "ts_code", "trade_date", "pct_chg", "next_sealed",
        "vol_ratio", "boards", "one_word", "t_word",
    ) if c in df.columns]
    if df.empty or "ts_code" not in cols:
        return pd.DataFrame()
    d = df[cols].copy()
    g = d.groupby("ts_code", sort=False)
    d["next_pct"] = g["pct_chg"].shift(-1)
    # 5日累计涨幅（复权累乘），用 log 前缀和向量化，避免逐股 rolling（259万行从 9s 降到 0.2s）
    pct = pd.to_numeric(d["pct_chg"], errors="coerce").fillna(0.0).to_numpy(dtype=float)
    log_growth = np.log1p(pct / 100.0)
    prefix = np.concatenate([[0.0], np.cumsum(log_growth)])
    codes = d["ts_code"].to_numpy()
    starts = np.flatnonzero(np.r_[True, codes[1:] != codes[:-1]])
    bounds = np.r_[starts, len(d)]
    p5 = np.full(len(d), np.nan)
    for a, b in zip(bounds[:-1], bounds[1:]):
        if b - a >= 5:
            p5[a + 4:b] = np.expm1(prefix[a + 5:b + 1] - prefix[a:b - 4]) * 100.0
    d["pct5"] = p5
    return d


def _bucket_array(d: pd.DataFrame) -> np.ndarray:
    pct = pd.to_numeric(d["next_pct"], errors="coerce").to_numpy(dtype=float)
    sealed = d["next_sealed"].fillna(False).astype(bool).to_numpy()
    out = np.full(len(d), "", dtype=object)
    out[sealed] = "封板"
    rest = ~sealed
    out[rest & (pct < 0)] = "下跌"
    out[rest & (pct >= 0) & (pct < 3)] = "0-3%"
    out[rest & (pct >= 3) & (pct < 5)] = "3-5%"
    out[rest & (pct >= 5) & (pct < 7)] = "5-7%"
    out[rest & (pct >= 7) & (pct < 9)] = "7-9%"
    out[rest & (pct >= 9)] = "9%+未封"
    out[np.isnan(pct) & rest] = ""
    return out


def _fund_bucket(v) -> str:
    if v is None or v != v:
        return "未知"
    v = float(v)
    return "缩量" if v < 0.8 else ("温和" if v < 1.5 else ("放量" if v < 3.0 else "巨量"))


def _tech_bucket(v) -> str:
    if v is None or v != v:
        return "未知"
    v = float(v)
    return "下跌" if v < 0 else ("温和" if v < 8 else ("强势" if v < 20 else "过热"))


def _emotion_bucket(v) -> str:
    n = int(v or 0)
    return "首板" if n <= 1 else ("2板" if n == 2 else "3板+")


def _wilson(hits: int, n: int) -> tuple[float, float]:
    if n <= 0:
        return 0.0, 100.0
    z = 1.96
    p = hits / n
    den = 1 + z * z / n
    c = (p + z * z / (2 * n)) / den
    m = z * sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / den
    return round(max(0.0, c - m) * 100, 1), round(min(1.0, c + m) * 100, 1)


def distribution(code: str, day, dimension: str = "all", lookback_days: int = 420) -> dict:
    """返回该股在指定维度视角下的次日涨幅历史分布。"""
    dimension = dimension if dimension in DIMENSIONS else "all"
    day_iso = day.isoformat()
    d = _sample_frame(day_iso, lookback_days)
    if d.empty:
        return {"available": False, "note": "本地暂无可用日线"}
    ts = code if "." in code else next(
        (c for c in d["ts_code"].unique() if str(c).split(".")[0] == code), code
    )
    cur = d[(d["ts_code"] == ts) & (d["trade_date"] == day_iso)]
    if cur.empty:
        return {"available": False, "note": "该股在目标日无行情"}
    row = cur.iloc[0]

    # 样本：目标日之前、次日涨幅已知的封板股与全市场股票（不分池，统计全体）
    s = d[d["trade_date"] < day_iso].copy()
    s = s[s["next_pct"].notna() & s["next_sealed"].notna()]
    if s.empty:
        return {"available": False, "note": "目标日之前没有可用的历史样本"}
    s["bucket"] = _bucket_array(s)

    base_total = len(s)
    base_counts = s["bucket"].value_counts()

    # 维度同档筛选
    if dimension == "fund":
        target_label = _fund_bucket(row.get("vol_ratio"))
        mask = s["vol_ratio"].map(_fund_bucket) == target_label
        feat = f"量比 {float(row['vol_ratio']):.2f}" if row.get("vol_ratio") == row.get("vol_ratio") else "量比缺失"
    elif dimension == "tech":
        target_label = _tech_bucket(row.get("pct5"))
        mask = s["pct5"].map(_tech_bucket) == target_label
        feat = f"5日涨幅 {float(row['pct5']):+.1f}%" if row.get("pct5") == row.get("pct5") else "动能缺失"
    elif dimension == "emotion":
        target_label = _emotion_bucket(row.get("boards"))
        mask = s["boards"].map(_emotion_bucket) == target_label
        feat = f"连板 {int(row.get('boards') or 0)} 板"
    else:
        target_label = "全部"
        mask = pd.Series(True, index=s.index)
        feat = "不筛选，全市场历史样本"

    use = s[mask]
    n = len(use)
    if n < SAMPLE_WARN:
        # 小样本：向基准收缩，避免极端概率
        use = s
        n = base_total
        shrunk = True
    else:
        shrunk = False
    counts = use["bucket"].value_counts()
    hi, lo = _wilson(int(counts.get("封板", 0)), n)

    buckets = []
    for b in BUCKETS:
        k = int(counts.get(b, 0))
        buckets.append({
            "label": b,
            "prob_pct": round(k / n * 100, 1) if n else 0.0,
            "base_pct": round(int(base_counts.get(b, 0)) / base_total * 100, 1),
            "samples": k,
        })

    notes = [
        f"基于目标日之前 {base_total} 个真实历史样本，统计次日涨幅落入各区间的频率。",
        f"视角：{DIM_LABELS[dimension]} · {target_label}（{feat}），同档样本 {len(s[mask])} 例。"
        if dimension != "all" else "视角：全样本基准。",
    ]
    if shrunk:
        notes.append(f"同档样本不足 {SAMPLE_WARN} 例，已回退全市场基准，避免小样本失真。")
    notes.append("封板单列一档，与涨幅区间互斥；历史经验频率非预测，不构成投资建议。")

    return {
        "available": True,
        "code": ts,
        "date": day_iso,
        "dimension": dimension,
        "dimension_label": DIM_LABELS[dimension],
        "feature": {"label": target_label, "value": feat},
        "samples": n,
        "total_samples": base_total,
        "shrunk": shrunk,
        "buckets": buckets,
        "ci_low_pct": lo,
        "ci_high_pct": hi,
        "note": " ".join(notes),
    }
