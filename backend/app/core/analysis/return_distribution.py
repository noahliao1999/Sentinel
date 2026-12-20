"""个股次日涨幅分布：上涨 / 下跌分开，各含阶段档位与封板。

用途：详情页从「资金面 / 技术面 / 情绪面」多维度组合视角重新分析同一只票。
- 同状态基准：目标股当日涨停封板/涨停炸板/跌停封板/跌停炸板时，样本限定为历史上
  处于同一状态的股票（次日结局已知）。全市场涨跌本就接近 50/50，直接用全样本
  会掩盖「涨停后次日偏强、炸板/跌停后次日偏弱」的真实差异。
- 可单选或多选维度组合：组合时按 AND 同时满足该股在各维度的同档条件筛选历史样本，
  并与同状态基准对比；组合样本不足时逐级放宽，避免小样本失真。
- 上涨侧：0-3% / 3-5% / 5-7% / 7-9% / 9%+未封 / 封板；
  下跌侧：0~-3% / 3~5% / 5~7% / 7~9% / 9%+跌停（按跌幅绝对值分档）。
- 全部分布求和为 100%，上涨/下跌各自给出总概率。
- 全部基于目标日之前的历史样本；次日涨幅来自样本行的下一天（<= 目标日），
  目标日自身结局不进入样本，严格防未来函数。
- 这是历史经验频率，不是预测，不构成投资建议。
"""

from __future__ import annotations

from functools import lru_cache
from math import sqrt

import numpy as np
import pandas as pd

from . import next_limit

UP_BUCKETS = ["0-3%", "3-5%", "5-7%", "7-9%", "9%+未封", "封板"]
DOWN_BUCKETS = ["0~-3%", "3~5%", "5~7%", "7~9%", "9%+跌停"]
BUCKETS = UP_BUCKETS + DOWN_BUCKETS  # 兼容旧平铺字段
DIMENSIONS = ("fund", "tech", "emotion")
DIM_LABELS = {
    "fund": "资金面", "tech": "技术面", "emotion": "情绪面",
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
        "sealed_up", "touch_up", "touch_down", "sealed_down",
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
    """互斥穷尽的档位数组：上涨 6 档 + 下跌 5 档，NaN 为空串。"""
    pct = pd.to_numeric(d["next_pct"], errors="coerce").to_numpy(dtype=float)
    sealed = d["next_sealed"].fillna(False).astype(bool).to_numpy()
    out = np.full(len(d), "", dtype=object)
    up = ~np.isnan(pct) & (pct >= 0)
    down = ~np.isnan(pct) & (pct < 0) & ~sealed
    # 封板单列一档并优先判定（真实数据封板涨幅必为正；合并不自洽数据也从封板计）
    up_no_seal = up & ~sealed
    out[sealed] = "封板"
    out[up_no_seal & (pct < 3)] = "0-3%"
    out[up_no_seal & (pct >= 3) & (pct < 5)] = "3-5%"
    out[up_no_seal & (pct >= 5) & (pct < 7)] = "5-7%"
    out[up_no_seal & (pct >= 7) & (pct < 9)] = "7-9%"
    out[up_no_seal & (pct >= 9)] = "9%+未封"
    # 下跌按跌幅绝对值分档
    loss = np.abs(pct)
    out[down & (loss < 3)] = "0~-3%"
    out[down & (loss >= 3) & (loss < 5)] = "3~5%"
    out[down & (loss >= 5) & (loss < 7)] = "5~7%"
    out[down & (loss >= 7) & (loss < 9)] = "7~9%"
    out[down & (loss >= 9)] = "9%+跌停"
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


# 同状态样本：目标股当日是涨停封板/炸板/跌停封板/炸板时，
# 只统计历史上处于同一种状态、且次日结局已知的股票样本。
# 否则用全市场样本（50/50 基准）会掩盖「涨停后次日偏强、跌停后次日偏弱」的真实差异。
CONTEXT_LABELS = {
    "limit_up": "涨停封板",
    "broken_up": "涨停炸板",
    "limit_down": "跌停封板",
    "broken_down": "跌停炸板",
    "all": "全市场",
}


def _context_of(row: pd.Series) -> str:
    if row.get("sealed_up", False):
        return "limit_up"
    if row.get("sealed_down", False):
        return "limit_down"
    if row.get("touch_up", False):
        return "broken_up"
    if row.get("touch_down", False):
        return "broken_down"
    return "all"


def _context_mask(s: pd.DataFrame, context: str):
    """同状态样本的布尔掩码；缺列时退化为全样本。"""
    if context not in ("limit_up", "broken_up", "limit_down", "broken_down"):
        return pd.Series(True, index=s.index)
    if "sealed_up" not in s.columns:
        return pd.Series(True, index=s.index)
    sealed_up = s["sealed_up"].fillna(False).astype(bool)
    if context == "limit_up":
        return sealed_up
    if context == "broken_up":
        return s.get("touch_up", pd.Series(False, index=s.index)).fillna(False).astype(bool) & ~sealed_up
    sealed_down = s.get("sealed_down", pd.Series(False, index=s.index)).fillna(False).astype(bool)
    if context == "limit_down":
        return sealed_down
    return s.get("touch_down", pd.Series(False, index=s.index)).fillna(False).astype(bool) & ~sealed_down


def _wilson(hits: int, n: int) -> tuple[float, float]:
    if n <= 0:
        return 0.0, 100.0
    z = 1.96
    p = hits / n
    den = 1 + z * z / n
    c = (p + z * z / (2 * n)) / den
    m = z * sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / den
    return round(max(0.0, c - m) * 100, 1), round(min(1.0, c + m) * 100, 1)


def _dim_mask(s: pd.DataFrame, row: pd.Series, dim: str):
    """返回 (mask, label, feature_value)。"""
    if dim == "fund":
        label = _fund_bucket(row.get("vol_ratio"))
        vr = row.get("vol_ratio")
        feat = f"量比 {float(vr):.2f}" if vr == vr else "量比缺失"
        return s["vol_ratio"].map(_fund_bucket) == label, label, feat
    if dim == "tech":
        label = _tech_bucket(row.get("pct5"))
        p5 = row.get("pct5")
        feat = f"5日涨幅 {float(p5):+.1f}%" if p5 == p5 else "动能缺失"
        return s["pct5"].map(_tech_bucket) == label, label, feat
    label = _emotion_bucket(row.get("boards"))
    return s["boards"].map(_emotion_bucket) == label, label, f"连板 {int(row.get('boards') or 0)} 板"


def _normalize_dims(dimensions) -> list[str]:
    if isinstance(dimensions, str):
        raw = [x.strip() for x in dimensions.split(",")]
    else:
        raw = [str(x).strip() for x in (dimensions or [])]
    return [d for d in raw if d in DIMENSIONS]


def _bucket_rows(counts: pd.Series, labels: list[str], n: int,
                 base_counts: pd.Series, base_total: int) -> list[dict]:
    return [{
        "label": b,
        "prob_pct": round(int(counts.get(b, 0)) / n * 100, 1) if n else 0.0,
        "base_pct": round(int(base_counts.get(b, 0)) / base_total * 100, 1) if base_total else 0.0,
        "samples": int(counts.get(b, 0)),
    } for b in labels]


def distribution(code: str, day, dimensions=None, lookback_days: int = 420) -> dict:
    """返回该股在指定维度（可多选组合）视角下的次日涨幅分布。"""
    dims = _normalize_dims(dimensions)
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

    # 样本：目标日之前、次日涨幅已知；按目标股当日的涨跌停状态限定同状态样本。
    # 例：涨停封板股只与历史上涨停封板股比较，避免全市场 50/50 基准淹没真实差异。
    context = _context_of(row)
    context_label = CONTEXT_LABELS[context]
    s = d[d["trade_date"] < day_iso].copy()
    s = s[s["next_pct"].notna() & s["next_sealed"].notna()]
    if s.empty:
        return {"available": False, "note": "目标日之前没有可用的历史样本"}
    state_fallback = False
    if context != "all":
        same = s[_context_mask(s, context)]
        if same.empty:
            state_fallback = True
        else:
            s = same
    s["bucket"] = _bucket_array(s)

    base_total = len(s)
    base_counts = s["bucket"].value_counts()

    # 维度组合：AND 同时满足；记录每个维度的标签与特征值
    features = []
    combos = []
    for dim in dims:
        mask, label, feat = _dim_mask(s, row, dim)
        features.append({
            "dim": dim, "name": DIM_LABELS[dim], "label": label, "value": feat,
        })
        combos.append(mask)

    if combos:
        combined = combos[0]
        for m in combos[1:]:
            combined = combined & m
    else:
        combined = pd.Series(True, index=s.index)

    use = s[combined]
    n = len(use)
    shrunk = False
    relaxed = 0
    if n < SAMPLE_WARN and len(combos) > 1:
        # 组合样本不足：逐级减少一个维度约束（从保留最多的维度开始）
        for keep in range(len(combos) - 1, 0, -1):
            m = combos[0]
            for extra in combos[1:keep]:
                m = m & extra
            cand = s[m]
            if len(cand) >= SAMPLE_WARN:
                use, n, relaxed = cand, len(cand), len(combos) - keep
                break
    if n < SAMPLE_WARN:
        use, n, shrunk = s, base_total, True

    counts = use["bucket"].value_counts()
    up_rows = _bucket_rows(counts, UP_BUCKETS, n, base_counts, base_total)
    down_rows = _bucket_rows(counts, DOWN_BUCKETS, n, base_counts, base_total)
    up_prob = round(sum(r["prob_pct"] for r in up_rows), 1)
    down_prob = round(sum(r["prob_pct"] for r in down_rows), 1)
    up_base = round(sum(r["base_pct"] for r in up_rows), 1)
    down_base = round(sum(r["base_pct"] for r in down_rows), 1)
    hi, lo = _wilson(int(counts.get("封板", 0)), n)

    label = (" + ".join(f["name"] for f in features) if features
             else f"{context_label}基准")
    view = (" + ".join(f"{f['name']}·{f['label']}" for f in features)
            if features else f"{context_label}基准")
    state_note = (f"目标股当日为{context_label}，统计目标日之前 {base_total} 个同状态真实样本"
                  if context != "all"
                  else f"目标股当日无涨跌停状态，统计目标日之前 {base_total} 个全市场真实样本")
    notes = [
        f"{state_note}的次日涨幅分布。",
        f"视角：{view}（{'；'.join(f['value'] for f in features)}），同档样本 {len(s[combined])} 例。"
        if features else f"视角：{context_label}基准，不做维度筛选。",
    ]
    if state_fallback:
        notes.append("该状态的同档历史样本不足，已回退全市场样本。")
    if relaxed:
        notes.append(f"组合样本不足 {SAMPLE_WARN} 例，已放宽 {relaxed} 个维度约束。")
    if shrunk:
        notes.append(f"同档样本不足 {SAMPLE_WARN} 例，已回退{context_label}基准，避免小样本失真。")
    notes.append("上涨与下跌互斥穷尽；封板单列一档；历史经验频率非预测，不构成投资建议。")

    return {
        "available": True,
        "code": ts,
        "date": day_iso,
        "dimensions": dims,
        "dimension": dims[0] if len(dims) == 1 else ("all" if not dims else "combo"),
        "dimension_label": label,
        "context": context,
        "context_label": context_label,
        "feature": {
            "label": " + ".join(f["label"] for f in features) if features else context_label,
            "value": ("；".join(f["value"] for f in features) if features
                      else f"不筛选，{context_label}股票的历史样本"),
        },
        "features": features,
        "samples": n,
        "total_samples": base_total,
        "shrunk": shrunk,
        "relaxed": relaxed,
        "up": {"prob_pct": up_prob, "base_pct": up_base, "buckets": up_rows},
        "down": {"prob_pct": down_prob, "base_pct": down_base, "buckets": down_rows},
        # 兼容旧平铺字段
        "buckets": up_rows + down_rows,
        "up_prob_pct": up_prob,
        "down_prob_pct": down_prob,
        "ci_low_pct": lo,
        "ci_high_pct": hi,
        "note": " ".join(notes),
    }
