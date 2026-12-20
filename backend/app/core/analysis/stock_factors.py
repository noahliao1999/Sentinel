"""个股三维分析：资金面 / 技术面 / 情绪面（0-100 参考刻度，非预测）。

重要口径说明（务必原样展示给用户）：
- 本地只有真实日线 OHLCV/成交额，**没有主力资金流、大单、龙虎榜等数据**。
  因此「资金面」是**量价代理指标**（量比、放量上涨/缩量下跌、成交活跃度、
  资金承接强度），不是真实主力资金净流入，不能当作真金白银的流向。
- 技术面用均线、位置、动能、突破等经典日线指标；情绪面用当日全市场
  封板家数/晋级率、个股连板高度与封板形态、行业热度。
- 三维分数均为 **0-100 的相对刻度**：50 为中性，越高越偏强，仅作横向对比
  与自我参照，**不是收益率预测，也不构成投资建议**。
- 严格只用「目标日及之前」的数据，绝不引入未来函数。

三个维度各自输出：score(总分) / level(强弱档) / items(分项及说明) / note。
"""

from __future__ import annotations

from datetime import date

import numpy as np
import pandas as pd

from . import market


def _clip01(x) -> float:
    """把数值裁到 [0,1]，NaN -> 0。"""
    try:
        v = float(x)
    except (TypeError, ValueError):
        return 0.0
    if v != v:
        return 0.0
    return float(min(1.0, max(0.0, v)))


def _score(value: float | None, lo: float, hi: float, invert: bool = False) -> float | None:
    """线性映射到 0-100；value 为 None/NaN 时返回 None。"""
    if value is None or value != value:
        return None
    s = (float(value) - lo) / (hi - lo) if hi != lo else 0.5
    s = float(min(1.0, max(0.0, s)))
    if invert:
        s = 1.0 - s
    return round(s * 100.0, 1)


def _level(score: float | None) -> str:
    if score is None:
        return "数据不足"
    if score >= 70:
        return "偏强"
    if score >= 55:
        return "中性偏强"
    if score >= 45:
        return "中性"
    if score >= 30:
        return "中性偏弱"
    return "偏弱"


def _avg(vals: list[float | None]) -> float | None:
    v = [x for x in vals if x is not None and x == x]
    return round(float(np.mean(v)), 1) if v else None


def _dim(name: str, items: list[dict], note: str) -> dict:
    vals = [it["score"] for it in items if it.get("score") is not None]
    score = round(float(np.mean(vals)), 1) if vals else None
    return {
        "name": name,
        "score": score,
        "level": _level(score),
        "items": [it for it in items if it.get("show", True)],
        "note": note,
    }


def _series(df: pd.DataFrame, code: str) -> pd.DataFrame:
    """某股截至目标日的日线（df 已按日期升序且只含目标日及之前）。"""
    return df[df["ts_code"] == code].sort_values("trade_date")


def _fund(df: pd.DataFrame, sub: pd.DataFrame) -> dict:
    """资金面：量价代理，不含真实资金流数据。"""
    items: list[dict] = []
    if sub.empty:
        return _dim("资金面", items, "该股在目标日附近无日线，资金面无法计算")

    cur = sub.iloc[-1]
    vr = cur.get("vol_ratio", None)
    items.append({
        "name": "量比（量能）",
        "value": f"{vr:.2f}" if vr is not None and vr == vr else "—",
        "score": _score(vr, 0.7, 2.5) if vr is not None else None,
        "desc": "当日成交额 / 前5日均额，>1 为放量",
        "show": True,
    })

    # 放量上涨 / 缩量下跌：上涨日量比均值 - 下跌日量比均值
    tail = sub.tail(20)
    pct = pd.to_numeric(tail.get("pct_chg"), errors="coerce")
    volr = pd.to_numeric(tail.get("vol_ratio"), errors="coerce")
    up = volr[pct > 0]
    down = volr[pct < 0]
    if len(up) and len(down):
        lift = float(up.mean()) - float(down.mean())
        items.append({
            "name": "量价配合",
            "value": f"{lift:+.2f}",
            "score": _score(lift, -0.6, 0.8),
            "desc": "近20日上涨日量比均值 − 下跌日量比均值，>0 为放量涨/缩量跌",
            "show": True,
        })

    # 承接强度：当日收盘价在当日振幅中的位置，越高说明买盘承接越强
    hi = float(cur["high"]) if cur["high"] == cur["high"] else None
    lo = float(cur["low"]) if cur["low"] == cur["low"] else None
    cl = float(cur["close"]) if cur["close"] == cur["close"] else None
    if hi is not None and lo is not None and cl is not None:
        # 一字板（high==low==close）视为承接满分
        pos = 1.0 if abs(hi - lo) < 0.005 else (cl - lo) / (hi - lo)
        items.append({
            "name": "收盘承接",
            "value": f"{pos * 100:.0f}%",
            "score": round(pos * 100, 1),
            "desc": "收盘价在当日最高-最低区间的位置，越高买盘承接越强；一字板满分",
            "show": True,
        })

    # 成交活跃度：近20日日均成交额 / 前20日日均成交额
    amt = pd.to_numeric(sub["amount"], errors="coerce")
    if len(amt) >= 40:
        recent = float(amt.tail(20).mean())
        prior = float(amt.iloc[-40:-20].mean())
        if prior > 0:
            ratio = recent / prior
            items.append({
                "name": "活跃度趋势",
                "value": f"{ratio:.2f}x",
                "score": _score(ratio, 0.8, 2.0),
                "desc": "近20日日均额 / 前20日日均额，>1 为资金关注升温",
                "show": True,
            })
    return _dim(
        "资金面",
        items,
        "量价代理指标（量比/量价配合/承接/活跃度），本地无真实主力资金流数据，"
        "分数仅作参考刻度，非资金流向结论。",
    )


def _tech(df: pd.DataFrame, sub: pd.DataFrame) -> dict:
    """技术面：均线、位置、动能、突破。"""
    items: list[dict] = []
    if sub.empty:
        return _dim("技术面", items, "该股在目标日附近无日线，技术面无法计算")
    close = pd.to_numeric(sub["close"], errors="coerce").dropna()
    if close.empty:
        return _dim("技术面", items, "收盘价缺失，技术面无法计算")

    def ma(n: int) -> float | None:
        return float(close.tail(n).mean()) if len(close) >= n else None

    ma5, ma10, ma20 = ma(5), ma(10), ma(20)
    last = float(close.iloc[-1])
    if ma5 is not None and ma10 is not None and ma20 is not None:
        # 均线多头：close>ma5>ma10>ma20 得满分，越接近空头越低
        align = sum([last > ma5, ma5 > ma10, ma10 > ma20, last > ma20])
        items.append({
            "name": "均线排列",
            "value": f"{align}/4",
            "score": round(align / 4 * 100, 1),
            "desc": "收盘>MA5>MA10>MA20 计4项，多头排列越强分越高",
            "show": True,
        })
        bias = (last / ma20 - 1) * 100 if ma20 else None
        items.append({
            "name": "均线偏离",
            "value": f"{bias:+.1f}%" if bias is not None else "—",
            # 偏离过大（>25%）反而追高风险高，呈倒U：8%附近最优
            "score": _score(abs(bias or 0), 18.0, 2.0) if bias is not None else None,
            "desc": "收盘相对MA20偏离度，过低/过高均扣分，温和偏离更健康",
            "show": True,
        })

    # 位置：近60日区间位置
    tail = sub.tail(60)
    h = pd.to_numeric(tail["high"], errors="coerce").max()
    l = pd.to_numeric(tail["low"], errors="coerce").min()
    if h == h and l == l and h > l:
        pos = (last - l) / (h - l)
        items.append({
            "name": "60日位置",
            "value": f"{pos * 100:.0f}%",
            "score": round(pos * 100, 1),
            "desc": "收盘在近60日最高-最低区间的位置",
            "show": True,
        })

    # 动能：近5日 / 10日涨幅（复权 pct_chg 累乘）
    pct = pd.to_numeric(sub["pct_chg"], errors="coerce").dropna().to_numpy(dtype=float)
    def window(n: int) -> float | None:
        if len(pct) < n:
            return None
        return round((float(np.prod(1 + pct[-n:] / 100.0)) - 1) * 100, 2)
    p5, p10 = window(5), window(10)
    if p5 is not None:
        items.append({
            "name": "5日动能",
            "value": f"{p5:+.1f}%",
            "score": _score(p5, -8.0, 15.0),
            "desc": "近5日累计涨幅（复权），过热/过弱均影响评分",
            "show": True,
        })
    if p10 is not None:
        items.append({
            "name": "10日动能",
            "value": f"{p10:+.1f}%",
            "score": _score(p10, -15.0, 28.0),
            "desc": "近10日累计涨幅（复权）",
            "show": True,
        })
    return _dim(
        "技术面",
        items,
        "均线排列/偏离、60日位置、5日与10日动能均为日线技术指标，"
        "仅刻画当前趋势强弱，不预测后续涨跌。",
    )


def _sentiment(df: pd.DataFrame, sub: pd.DataFrame, names: dict, industries: dict,
               target_iso: str) -> dict:
    """情绪面：市场温度 + 个股封板质量 + 连板高度 + 行业热度。"""
    items: list[dict] = []
    if sub.empty:
        return _dim("情绪面", items, "该股在目标日无行情，情绪面无法计算")

    day = df[df["trade_date"] == target_iso]
    # 市场温度：当日封板家数 + 封板率（触板中真正封住的比例）
    sealed_n = int(day["sealed_up"].sum()) if not day.empty else 0
    touch_n = int(day["touch_up"].sum()) if not day.empty else 0
    seal_rate = sealed_n / touch_n if touch_n else 0.0
    items.append({
        "name": "市场封板家数",
        "value": f"{sealed_n} 家",
        "score": _score(sealed_n, 20, 100),
        "desc": "当日全市场收盘封涨停家数（统一涨跌停口径）",
        "show": True,
    })
    items.append({
        "name": "市场封板率",
        "value": f"{seal_rate * 100:.0f}%",
        "score": round(seal_rate * 100, 1),
        "desc": "当日触板个股中收盘封住的比例，越高情绪越稳",
        "show": True,
    })

    cur = sub.iloc[-1]
    boards = int(cur.get("boards", 0) or 0)
    items.append({
        "name": "个股连板高度",
        "value": f"{boards} 板",
        "score": _score(boards, 0, 5),
        "desc": "连续收盘封涨停天数（炸板打断），高度越高情绪越强也越热",
        "show": True,
    })

    # 封板质量：一字 > T字 > 普通封板 > 触板未封 > 普通
    if bool(cur.get("sealed_up", False)):
        if bool(cur.get("one_word", False)):
            quality, qscore = "一字板", 95.0
        elif bool(cur.get("t_word", False)):
            quality, qscore = "T字板", 80.0
        else:
            quality, qscore = "普通封板", 65.0
    elif bool(cur.get("touch_up", False)):
        quality, qscore = "触板未封", 40.0
    elif bool(cur.get("sealed_down", False)):
        quality, qscore = "跌停封死", 10.0
    else:
        quality, qscore = "未涨停", 25.0
    items.append({
        "name": "封板质量",
        "value": quality,
        "score": qscore,
        "desc": "一字/T字/普通封板/触板未封的强弱分层",
        "show": True,
    })

    # 行业热度：所属行业当日封板家数
    code = str(cur["ts_code"])
    ind = industries.get(code, "")
    if ind:
        peer_codes = [c for c, v in industries.items() if v == ind]
        ind_sealed = int(day[day["ts_code"].isin(peer_codes)]["sealed_up"].sum())
        items.append({
            "name": f"行业热度·{ind}",
            "value": f"{ind_sealed} 家",
            "score": _score(ind_sealed, 0, 6),
            "desc": "所属行业当日封板家数，>3 家为板块联动明显",
            "show": True,
        })
    return _dim(
        "情绪面",
        items,
        "用当日全市场封板家数/封板率、个股连板高度与封板形态、行业联动刻画情绪冷热，"
        "属同步情绪描述，不代表后续延续。",
    )


def analyze(code: str, day: date, lookback_days: int = 420) -> dict:
    """给出个股在 day 收盘后的资金/技术/情绪三维参考分数。

    复用 next_limit._table 的日线表（已按目标日截断、含统一口径涨跌停标记）。
    """
    target_iso = day.isoformat()
    df = next_limit_table(target_iso, lookback_days)
    if df.empty or "sealed_up" not in df.columns:
        return {"available": False, "note": "本地暂无可用日线"}
    # 显式截断到目标日及之前，杜绝任何未来数据混入（纵深防御）
    df = df[df["trade_date"].astype(str).str[:10] <= target_iso]

    ts = code if "." in code else next(
        (c for c in df["ts_code"].unique() if str(c).split(".")[0] == code), code
    )
    sub = _series(df, ts)
    if sub.empty or not (sub["trade_date"] == target_iso).any():
        return {"available": False, "note": "该股在目标日无本地行情"}
    names = market._name_map()
    industries = market._load_industry()

    fund = _fund(df, sub)
    tech = _tech(df, sub)
    senti = _sentiment(df, sub, names, industries, target_iso)
    dims = [fund, tech, senti]
    overall = _avg([d["score"] for d in dims])
    return {
        "available": True,
        "date": target_iso,
        "overall": overall,
        "overall_level": _level(overall),
        "dimensions": dims,
        "note": ("资金面为量价代理（本地无真实主力资金流数据）；三维分数为0-100相对刻度，"
                 "50中性，仅作参考，不是收益预测，不构成投资建议。"),
    }


def next_limit_table(target_iso: str, lookback_days: int) -> pd.DataFrame:
    """取目标日及之前的全市场日线特征表（延迟导入避免循环）。"""
    from .next_limit import _table  # 局部导入：next_limit 不反向依赖本模块
    return _table(target_iso, lookback_days)
