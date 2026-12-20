"""个股次日涨幅分布：上涨 / 下跌分开，各含阶段档位与封板。

用途：详情页从「资金面 / 技术面 / 情绪面」多维度组合视角重新分析同一只票。
- 默认个股视角（scope=stock）：先用目标股当日的涨跌停状态限定同状态样本，再以该股
  自身历史同状态样本为主，叠加全市场同状态样本作为贝叶斯先验平滑。这样不同股票
  会有不同分布，样本少时自动向市场基准靠拢，不会因几例样本乱跳。
- 市场基准视角（scope=market）：只用同状态全市场样本，便于对照；同状态股票数值相同
  是统计口径本身决定的，不代表取数错误。
- 可单选或多选维度组合：组合时按 AND 同时满足该股在各维度的同档条件筛选历史样本；
  个股视角同档满 3 例即保留该维度差异（市场基准仍用 60 例门槛），不足时逐级放宽再回退；
  平滑强度按个股样本量自适应（个股占约 2/3），避免维度切换后都回退成同一个数。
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
# 个股历史同状态样本本就少（涨停票常只有十几例），维度筛选不能套用市场的 60 例门槛，
# 否则每个维度都会回退成同一组样本，看起来像没筛选。个股同档有 3 例即可保留差异。
STOCK_DIM_MIN = 3
# 个股样本 : 市场先验 ≈ 1 : 0.45，个股自身占约 2/3；小样本时先验不低于 3 例避免极端乱跳，
# 大样本时先验封顶 15 例，保证个股自身数据始终主导，不会被市场基准淹成同一个数。
STOCK_PRIOR_RATIO = 0.45
STOCK_PRIOR_MIN = 3.0
STOCK_PRIOR_MAX = 15.0


def _stock_prior_strength(n: int) -> float:
    """个股样本量自适应先验强度：样本越少先验越轻，但始终保留个股自身差异。"""
    return round(max(STOCK_PRIOR_MIN, min(STOCK_PRIOR_MAX, n * STOCK_PRIOR_RATIO)), 2)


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


def _select_mask(combos, frame: pd.DataFrame, min_samples: int = SAMPLE_WARN):
    """AND 组合筛选；样本不足 min_samples 时从后往前放宽，返回 (mask, n, 放宽数, 保留维数)。"""
    combined = combos[0] if combos else pd.Series(True, index=frame.index)
    for extra in combos[1:]:
        combined = combined & extra
    n = int(combined.sum())
    relaxed = 0
    kept = len(combos)
    if n < min_samples and len(combos) > 1:
        for k in range(len(combos) - 1, 0, -1):
            cand = combos[0]
            for extra in combos[1:k]:
                cand = cand & extra
            if int(cand.sum()) >= min_samples:
                combined, n, relaxed, kept = cand, int(cand.sum()), len(combos) - k, k
                break
    return combined, n, relaxed, kept


def _bucket_rows(counts: pd.Series, labels: list[str], n: int,
                 base_counts: pd.Series, base_total: int,
                 prior_counts: pd.Series | None = None,
                 prior_n: int = 0, strength: float = 0.0) -> list[dict]:
    """个股样本 + 市场先验平滑；strength=0 时退化为纯频率。"""
    smooth = prior_counts is not None and prior_n > 0 and strength > 0
    den = n + strength if smooth else n
    rows = []
    for b in labels:
        hits = int(counts.get(b, 0))
        if den > 0:
            if smooth:
                p = (hits + strength * int(prior_counts.get(b, 0)) / prior_n) / den
            else:
                p = hits / n
        else:
            p = 0.0
        rows.append({
            "label": b,
            "prob_pct": round(p * 100, 1),
            "base_pct": round(int(base_counts.get(b, 0)) / base_total * 100, 1)
                        if base_total else 0.0,
            "samples": hits,
        })
    return rows


def distribution(code: str, day, dimensions=None, lookback_days: int = 420,
                 scope: str = "stock") -> dict:
    """返回该股次日涨幅分布。

    scope=stock（默认）：以该股自身历史同状态样本为主，用全市场同状态样本做平滑；
    scope=market：原来的同状态全市场基准，保留作对照。
    """
    dims = _normalize_dims(dimensions)
    scope = "stock" if scope == "stock" else "market"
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

    # 样本：目标日之前、次日涨幅已知；先按目标股当日状态限定同状态样本。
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

    market = s
    stock = s[s["ts_code"] == ts].copy()
    want_stock = scope == "stock" and not stock.empty
    base = stock if want_stock else market
    base_total = len(market)
    base_counts = market["bucket"].value_counts()

    # 维度组合：AND 同时满足；个股与市场分别生成掩码，供平滑时共用同一档位。
    features, base_combos, market_combos = [], [], []
    for dim in dims:
        b_mask, label, feat = _dim_mask(base, row, dim)
        m_mask, _, _ = _dim_mask(market, row, dim)
        features.append({
            "dim": dim, "name": DIM_LABELS[dim], "label": label, "value": feat,
        })
        base_combos.append(b_mask)
        market_combos.append(m_mask)

    # 个股视角用低门槛（同状态样本本就只有十几例），市场基准仍用 60 例门槛。
    dim_min = STOCK_DIM_MIN if want_stock else SAMPLE_WARN
    use_mask, n, relaxed, kept = _select_mask(base_combos, base, dim_min)
    # 市场先验按保留下来的维度同档取，市场样本充足，仍用市场门槛。
    prior_mask, prior_n, _, _ = _select_mask(market_combos[:kept], market, SAMPLE_WARN)

    shrunk = False
    stock_fallback = scope == "stock" and stock.empty
    if want_stock and n < STOCK_DIM_MIN:
        # 个股同档样本不足 3 例：回退该股全部同状态样本，维度不再区分。
        use, n = base, len(base)
        prior_mask, prior_n = pd.Series(True, index=market.index), len(market)
        strength, effective_stock, shrunk, relaxed = _stock_prior_strength(n), True, True, 0
    elif want_stock:
        use = base[use_mask]
        strength, effective_stock = _stock_prior_strength(n), True
    else:
        use = market[use_mask]
        effective_stock, strength = False, 0.0
        if n < SAMPLE_WARN:
            use, n, shrunk = market, len(market), True
            prior_mask, prior_n = pd.Series(True, index=market.index), len(market)
    if prior_n == 0:
        strength = 0.0
        effective_stock = False

    counts = use["bucket"].value_counts()
    prior_counts = market[prior_mask]["bucket"].value_counts()
    up_rows = _bucket_rows(counts, UP_BUCKETS, n, base_counts, base_total,
                           prior_counts, prior_n, strength)
    down_rows = _bucket_rows(counts, DOWN_BUCKETS, n, base_counts, base_total,
                             prior_counts, prior_n, strength)
    up_prob = round(sum(r["prob_pct"] for r in up_rows), 1)
    down_prob = round(sum(r["prob_pct"] for r in down_rows), 1)
    up_base = round(sum(r["base_pct"] for r in up_rows), 1)
    down_base = round(sum(r["base_pct"] for r in down_rows), 1)
    hi, lo = _wilson(int(counts.get("封板", 0)), n)

    scope_label = "个股历史" if effective_stock else f"{context_label}基准"
    label = (" + ".join(f["name"] for f in features) if features else scope_label)
    view = (" + ".join(f"{f['name']}·{f['label']}" for f in features)
            if features else scope_label)
    state_note = (f"目标股当日为{context_label}，统计目标日之前 {base_total} 个同状态真实样本"
                  if context != "all"
                  else f"目标股当日无涨跌停状态，统计目标日之前 {base_total} 个全市场真实样本")
    notes = [
        f"{state_note}的次日涨幅分布。",
        f"视角：{view}（{'；'.join(f['value'] for f in features)}），同档样本 {len(base[use_mask])} 例。"
        if features else f"视角：{scope_label}，不做维度筛选。",
    ]
    if effective_stock:
        weight = round(n / (n + strength) * 100) if n + strength else 0
        notes.append(f"以该股自身历史样本 {len(stock)} 例为主，用{context_label}市场样本 "
                     f"{prior_n} 例平滑（本次个股权重约 {weight}%），保留个股自身差异。")
    elif stock_fallback:
        notes.append("该股在该状态没有历史样本，已回退市场同状态样本。")
    if state_fallback:
        notes.append("该状态的同档历史样本不足，已回退全市场样本。")
    if relaxed:
        notes.append(f"组合样本不足 {SAMPLE_WARN} 例，已放宽 {relaxed} 个维度约束。")
    if shrunk:
        fallback = "个股历史同状态样本" if effective_stock else f"{context_label}基准"
        notes.append(f"同档样本不足 {SAMPLE_WARN} 例，已回退{fallback}，避免小样本失真。")
    notes.append("上涨与下跌互斥穷尽；封板单列一档；历史经验频率非预测，不构成投资建议。")

    return {
        "available": True,
        "code": ts,
        "date": day_iso,
        "dimensions": dims,
        "dimension": dims[0] if len(dims) == 1 else ("all" if not dims else "combo"),
        "dimension_label": label,
        "scope": scope,
        "scope_label": scope_label,
        "context": context,
        "context_label": context_label,
        "feature": {
            "label": " + ".join(f["label"] for f in features) if features else context_label,
            "value": ("；".join(f["value"] for f in features) if features
                      else ("以该股自身历史同状态样本为主" if effective_stock
                            else f"不筛选，{context_label}股票的历史样本")),
        },
        "features": features,
        "samples": n,
        "total_samples": base_total,
        "stock_samples": int(len(stock)),
        "prior_samples": int(prior_n),
        "smoothed": bool(effective_stock and strength > 0),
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
