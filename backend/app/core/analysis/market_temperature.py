"""市场温度：0-100 的每日市场冷热刻度（独立参考指标）。

把「今天市场有多热」压缩成一个 0-100 的分数 + 四档定性，再用八个分项解释
分数从哪来。全部按目标日及之前的真实数据计算，严格防未来函数：

1. 市场广度（权重 18）：上涨家数 / (上涨 + 下跌)
2. 涨停/跌停结构（16）：涨停家数与跌停家数的净效应
3. 封板质量（12）：封板率 = 封住 / (封住 + 炸板)
4. 连板高度（10）：当日最高连板数
5. 赚钱效应（10）：昨日涨停股今日平均溢价
6. 量能强度（14）：两市成交额 / 前 20 个交易日均量（只回看过去）
7. 主力资金（12）：大盘主力净占比
8. 指数趋势（8）：三大指数当日均涨幅 + 等权指数相对 MA20

数据来源：本地真实日线（涨停/跌停/宽度/连板/溢价/等权指数）+
东方财富历史接口（指数与成交额、大盘资金流）。东财数据按目标日截断，
单项缺失只剔除该项并把权重按比例分摊到其余可用维度，不编造数值。

历史序列中每一天的指标均只使用该日及之前的数据；当日涨停/跌停/连板可
由 API 层用打板四池（东财榜单优先）同源口径覆盖，保证与打板页一致。
"""

from __future__ import annotations

from datetime import date, timedelta
from functools import lru_cache

import httpx
import pandas as pd

from data.service import DataService

from . import market_macro, sentiment

TENCENT_KLINE_URL = "https://web.ifzq.gtimg.cn/appstock/app/fqkline/get"
TENCENT_SYMBOLS = {"上证指数": "sh000001", "深证成指": "sz399001", "创业板指": "sz399006"}

# 分档：阈值从高到低，分数 >= 阈值即落入该档
GRADE_BANDS = [
    (85.0, "过热", "hot"),
    (60.0, "活跃", "warm"),
    (30.0, "偏冷", "cool"),
    (0.0, "冰点", "ice"),
]

GRADE_NOTES = {
    "hot": "温度进入过热区：情绪亢奋、次日容易分歧，追高需谨慎并留意兑现节奏。",
    "warm": "温度处于活跃区：赚钱效应尚可，可围绕主线龙头，但仍需个股信号确认。",
    "cool": "温度偏冷：赚钱效应不足，控制仓位、减少试错，等待修复信号。",
    "ice": "温度处于冰点区：情绪低迷，多看少动，等待放量与跌停收敛后的修复。",
}

RULE_TEXT = (
    "八维度加权：市场广度 18 / 涨停跌停结构 16 / 封板质量 12 / 连板高度 10 / "
    "赚钱效应 10 / 量能强度 14 / 主力资金 12 / 指数趋势 8（合计 100）。"
    "分档：<30 冰点，30-59 偏冷，60-84 活跃，>=85 过热。"
    "每个分项按固定线性规则折算到 0-100 分，总分按可用维度权重归一；"
    "所有数据只取目标日及之前，历史日与当日均不含未来信息。"
)


def _clamp(v: float) -> float:
    return max(0.0, min(100.0, v))


def _pct_text(v: float | None) -> str:
    return "—" if v is None else f"{v:+.1f}%"


# ---------------- 东财历史序列（指数/成交额/大盘资金流） ----------------

def _fetch_tencent_index(symbol: str, day_iso: str, n: int = 45) -> list[dict]:
    """腾讯指数历史 K 线兜底（东财 K 线接口不可用时）：只返回到目标日为止。"""
    resp = httpx.get(
        TENCENT_KLINE_URL,
        params={"param": f"{symbol},day,,{day_iso},{n},qfq"},
        headers={"User-Agent": market_macro.UA},
        timeout=market_macro.TIMEOUT,
    )
    resp.raise_for_status()
    node = ((resp.json().get("data") or {}).get(symbol) or {})
    rows = node.get("day") or node.get("qfqday") or []
    out: list[dict] = []
    for row in rows:
        if len(row) < 3:
            continue
        try:
            out.append({"day": str(row[0]), "close": float(row[2])})
        except (TypeError, ValueError):
            continue
    return [k for k in out if k["day"] <= day_iso]


def _fetch_index_series(day_iso: str, n: int = 45) -> dict[str, dict[str, dict]]:
    """三大指数截至目标日的日线序列：day -> 指数名 -> {close, pct}。"""
    out: dict[str, dict[str, dict]] = {}
    for name, secid in market_macro.INDICES:
        ks: list[dict] = []
        try:
            ks = market_macro._kline(secid, day_iso, n)
        except Exception:
            ks = []
        if not ks:
            try:
                ks = _fetch_tencent_index(TENCENT_SYMBOLS.get(name, ""), day_iso, n)
            except Exception:
                ks = []
        if not ks:
            continue
        prev_close = None
        for k in ks:
            if k["day"] > day_iso:
                continue
            pct = round((k["close"] / prev_close - 1.0) * 100.0, 2) if prev_close else None
            out.setdefault(k["day"], {})[name] = {"close": k["close"], "pct": pct}
            prev_close = k["close"]
    return out


def _fetch_fund_series(day_iso: str, n: int = 45) -> dict[str, dict]:
    """大盘资金流历史：day -> {net_yi 主力净流入亿元, net_pct 主力净占比%}。"""
    data = market_macro._get_json(market_macro.FFLOW_URL, {
        "secid": "1.000001", "fields1": "f1,f2,f3,f7",
        "fields2": "f51,f52,f53,f54,f55,f56,f57",
        "klt": 101, "lmt": n,
    })
    out: dict[str, dict] = {}
    for line in ((data.get("data") or {}).get("klines") or []):
        p = line.split(",")
        if len(p) < 7:
            continue
        try:
            out[p[0]] = {"net_yi": round(float(p[1]) / 1e8, 1), "net_pct": float(p[6])}
        except ValueError:
            continue
    return out


@lru_cache(maxsize=64)
def _market_series(day_iso: str) -> dict:
    """东财历史序列（目标日及之前）：三大指数均涨幅、大盘主力资金流。

    接口不可用时对应字段为空，由本地日线口径降级补齐（指数趋势）或剔除该项（资金）。
    """
    index_map: dict[str, dict[str, dict]] = {}
    fund_map: dict[str, dict] = {}
    try:
        index_map = _fetch_index_series(day_iso)
    except Exception:
        index_map = {}
    try:
        fund_map = _fetch_fund_series(day_iso)
    except Exception:
        fund_map = {}

    idx_pct: dict[str, float] = {}
    for d in sorted(index_map):
        pcts = [v["pct"] for v in index_map[d].values() if v.get("pct") is not None]
        if pcts:
            idx_pct[d] = round(sum(pcts) / len(pcts), 2)

    return {
        "index_pct": idx_pct,
        "fund": fund_map,
        "index_available": bool(idx_pct),
        "fund_available": bool(fund_map),
    }


# ---------------- 本地日线的每日指标 ----------------

def _amount_ratios(amount_by_day: pd.Series) -> dict[str, float]:
    """每日成交额 / 之前 20 个交易日均值（只回看过去，防未来函数）。"""
    days = list(amount_by_day.index)
    vals = amount_by_day.tolist()
    out: dict[str, float] = {}
    for i, day in enumerate(days):
        prev = [v for v in vals[max(0, i - 20):i] if v is not None and v == v and v > 0]
        cur = vals[i]
        if len(prev) >= 5 and cur is not None and cur == cur and cur > 0:
            out[day] = round(cur / (sum(prev) / len(prev)), 3)
    return out


@lru_cache(maxsize=64)
def _local_daily(day_iso: str, history: int) -> dict:
    """本地日线算出的最近 history 个交易日指标（含等权指数 MA20、成交额与量能比）。"""
    target = date.fromisoformat(day_iso)
    span = max(160, history * 3 + 80)
    svc = DataService()
    frame = svc.daily(target - timedelta(days=span), target)
    if frame is None or frame.empty:
        raise ValueError("没有可用日线数据")
    out = sentiment.compute(frame, target, names=svc.names(),
                            recent=history, ma_window=20)
    actual = date.fromisoformat(out["date"])

    d = frame.copy()
    d["trade_date"] = pd.to_datetime(d["trade_date"]).dt.date
    d = d[d["trade_date"] <= actual]
    mean = d.groupby("trade_date")["pct_chg"].mean().sort_index()
    idx = (1.0 + mean / 100.0).cumprod()
    ma = idx.rolling(20, min_periods=20).mean()
    above: dict[str, bool | None] = {}
    for dt in idx.index:
        mv = ma.get(dt)
        above[dt.isoformat()] = bool(idx[dt] > mv) if mv is not None and mv == mv else None

    # 全市场成交额（本地日线 amount 单位为千元）与相对前 20 日均量的量能比
    amount_sum = pd.to_numeric(d["amount"], errors="coerce").groupby(d["trade_date"]).sum()
    amount_sum = amount_sum.sort_index()
    amount_yi = {dt.isoformat(): round(v / 1e5, 1) for dt, v in amount_sum.items()}
    ratio_map = _amount_ratios(amount_sum)
    ratio_by_day = {dt.isoformat(): v for dt, v in ratio_map.items()}

    rows = []
    for r in out["recent"]:
        day_key = r["day"]
        rows.append({
            "day": day_key,
            "up": r.get("up"), "down": r.get("down"),
            "breadth_pct": r.get("breadth_pct"), "avg_pct": r.get("avg_pct"),
            "limit_up": r.get("limit_up"), "sealed_up": r.get("sealed_up"),
            "broken": r.get("broken"), "broken_rate": r.get("broken_rate"),
            "limit_down": r.get("limit_down"), "premium_pct": r.get("premium_pct"),
            "max_board": r.get("max_board"),
            "above_ma": above.get(day_key),
            "amount_yi": amount_yi.get(day_key),
            "amount_ratio": ratio_by_day.get(day_key),
        })
    return {"date": out["date"], "rows": rows}


def _rows_for(day_iso: str, history: int) -> tuple[str, list[dict]]:
    """本地日线行 + 东财序列按日对齐（只按行里的日期取值，天然不含未来）。"""
    local = _local_daily(day_iso, history)
    actual = local["date"]
    series = _market_series(actual)
    rows: list[dict] = []
    for base in local["rows"]:
        d = base["day"]
        row = dict(base)
        row["idx_avg_pct"] = series["index_pct"].get(d)
        fund = series["fund"].get(d) or {}
        row["main_net_yi"] = fund.get("net_yi")
        row["main_net_pct"] = fund.get("net_pct")
        rows.append(row)
    return actual, rows


# ---------------- 分项打分 ----------------

def _level(score: float | None) -> tuple[str, str]:
    if score is None:
        return "—", "na"
    if score >= 70:
        return "偏强", "strong"
    if score >= 45:
        return "中性", "mid"
    return "偏弱", "weak"


def _dim(key: str, name: str, weight: int, score: float | None,
         value: str, desc: str) -> dict:
    if score is None:
        level, level_key = _level(None)
        return {
            "key": key, "name": name, "weight": weight, "score": None,
            "available": False, "value": value, "desc": desc,
            "level": level, "level_key": level_key,
        }
    s = round(_clamp(score), 1)
    level, level_key = _level(s)
    return {
        "key": key, "name": name, "weight": weight, "score": s,
        "available": True, "value": value, "desc": desc,
        "level": level, "level_key": level_key,
    }


def _score_row(row: dict) -> tuple[list[dict], float | None, int]:
    """把一天的原始指标折算成八个分项得分与加权总分。"""
    dims: list[dict] = []

    # 1. 市场广度（18）
    breadth = row.get("breadth_pct")
    if breadth is not None:
        dims.append(_dim(
            "breadth", "市场广度", 18,
            (breadth - 20.0) / 60.0 * 100.0,
            f"上涨占比 {breadth:.1f}%",
            "上涨家数 / (上涨 + 下跌)：20% 对应 0 分，50% 对应 50 分，80% 及以上 100 分。",
        ))
    else:
        dims.append(_dim("breadth", "市场广度", 18, None, "—", "缺少涨跌家数，降级不计分。"))

    # 2. 涨停/跌停结构（16）
    lu, ld = row.get("limit_up"), row.get("limit_down")
    if lu is not None and ld is not None:
        score = min(lu / 80.0 * 100.0, 100.0) - min(ld * 6.0, 60.0)
        dims.append(_dim(
            "structure", "涨停/跌停结构", 16, score,
            f"涨停 {int(lu)} / 跌停 {int(ld)}",
            "涨停数按 80 家对应 100 分封顶，每 1 家跌停扣 6 分（最多扣 60 分）。",
        ))
    else:
        dims.append(_dim("structure", "涨停/跌停结构", 16, None, "—", "缺少涨跌停家数，降级不计分。"))

    # 3. 封板质量（12）
    sealed, broken = row.get("sealed_up"), row.get("broken")
    touched = (sealed + broken) if sealed is not None and broken is not None else None
    if touched:
        rate = sealed / touched * 100.0
        dims.append(_dim(
            "seal", "封板质量", 12, (rate - 30.0) / 60.0 * 100.0,
            f"封板率 {rate:.1f}%（炸板 {int(broken)} 家）",
            "封板率 = 封住 / (封住 + 炸板)：30% 对应 0 分，90% 及以上 100 分。",
        ))
    else:
        dims.append(_dim("seal", "封板质量", 12, None, "—",
                         "当日没有触及涨停的个股或缺少数据，降级不计分。"))

    # 4. 连板高度（10）
    mb = row.get("max_board")
    if mb is not None:
        dims.append(_dim(
            "height", "连板高度", 10, (mb - 1) / 5.0 * 100.0,
            f"最高 {int(mb)} 板",
            "最高连板数：1 板对应 0 分，每多 1 板 +20 分，6 板及以上 100 分。",
        ))
    else:
        dims.append(_dim("height", "连板高度", 10, None, "—", "缺少连板高度，降级不计分。"))

    # 5. 赚钱效应：昨日涨停溢价（10）
    premium = row.get("premium_pct")
    if premium is not None:
        dims.append(_dim(
            "premium", "赚钱效应", 10, 50.0 + premium * 12.0,
            f"昨涨停溢价 {_pct_text(premium)}",
            "昨日封板股今日平均涨跌幅：0% 对应 50 分，每 1% 约 ±12 分。",
        ))
    else:
        dims.append(_dim("premium", "赚钱效应", 10, None, "—",
                         "前一日无封板样本或缺少数据，降级不计分。"))

    # 6. 量能强度（14）
    ratio = row.get("amount_ratio")
    amount_yi = row.get("amount_yi")
    if ratio is not None and amount_yi is not None:
        dims.append(_dim(
            "volume", "量能强度", 14, 50.0 + (ratio - 1.0) * 125.0,
            f"两市成交 {amount_yi:.0f} 亿（20日均量 ×{ratio:.2f}）",
            "当日全市场成交额（本地日线合计）/ 前 20 个交易日均量：持平对应 50 分，每偏离 10% 约 ±12.5 分。",
        ))
    else:
        dims.append(_dim("volume", "量能强度", 14, None, "—",
                         "指数成交额或历史均量不可用，降级不计分。"))

    # 7. 主力资金（12）
    net_pct, net_yi = row.get("main_net_pct"), row.get("main_net_yi")
    if net_pct is not None:
        flow_text = (f"主力净占比 {net_pct:+.2f}%"
                     + (f"（净额 {net_yi:+.1f} 亿）" if net_yi is not None else ""))
        dims.append(_dim(
            "flow", "主力资金", 12, 50.0 + net_pct * 10.0, flow_text,
            "沪市大盘主力净占比：0% 对应 50 分，每 1% 约 ±10 分。",
        ))
    else:
        dims.append(_dim("flow", "主力资金", 12, None, "—",
                         "大盘资金流接口不可用，降级不计分。"))

    # 8. 指数趋势（8）：三大指数均涨幅 + 等权指数相对 MA20
    idx_avg = row.get("idx_avg_pct")
    local_avg = row.get("avg_pct")
    above = row.get("above_ma")
    if idx_avg is not None or local_avg is not None:
        used_idx = idx_avg is not None
        used_pct = idx_avg if used_idx else local_avg
        score = 50.0 + used_pct * 12.0
        ma_text = ("；MA20 数据不足" if above is None else
                   ("；等权指数站上 MA20" if above else "；等权指数低于 MA20"))
        if above is not None:
            score += 8.0 if above else -8.0
        value = (f"三大指数均涨幅 {_pct_text(used_pct)}" if used_idx
                 else f"等权涨跌幅 {_pct_text(used_pct)}（指数缺失降级）") + ma_text
        dims.append(_dim(
            "trend", "指数趋势", 8, score, value,
            "三大指数当日均涨幅每 1% 约 ±12 分；等权指数站上 MA20 +8 分、低于 -8 分；"
            "指数缺失时用本地全市场等权涨跌幅近似。",
        ))
    else:
        dims.append(_dim("trend", "指数趋势", 8, None, "—", "缺少指数与等权涨跌幅，降级不计分。"))

    available = [d for d in dims if d["available"] and d["score"] is not None]
    covered = sum(d["weight"] for d in available)
    if covered == 0:
        return dims, None, 0
    score = round(sum(d["score"] * d["weight"] for d in available) / covered, 1)
    return dims, score, covered


def _grade(score: float) -> tuple[str, str]:
    for threshold, label, key in GRADE_BANDS:
        if score >= threshold:
            return label, key
    return "冰点", "ice"


def _build_day(row: dict) -> dict:
    dims, score, covered = _score_row(row)
    if score is None:
        return {"day": row["day"], "score": None, "grade": "—", "grade_key": "na",
                "summary": "数据不足，无法计算市场温度。", "dimensions": dims,
                "weights_covered": 0}
    label, key = _grade(score)
    available = [d for d in dims if d["available"] and d["score"] is not None]
    strongest = max(available, key=lambda d: d["score"])
    weakest = min(available, key=lambda d: d["score"])
    summary = (
        f"{GRADE_NOTES[key]}最强项：{strongest['name']} {strongest['score']} 分；"
        f"最弱项：{weakest['name']} {weakest['score']} 分。"
    )
    return {
        "day": row["day"], "score": score, "grade": label, "grade_key": key,
        "summary": summary, "dimensions": dims, "weights_covered": covered,
    }


def _apply_override(row: dict, override: dict | None) -> dict:
    """用打板四池同源口径覆盖目标日涨停/跌停/炸板/连板数据。"""
    if not override or not isinstance(override, dict):
        return row
    out = dict(row)
    for key in ("limit_up", "sealed_up", "broken", "limit_down", "max_board"):
        val = override.get(key)
        if val is not None:
            out[key] = val
    if all(out.get(k) is not None for k in ("limit_up", "sealed_up", "broken")):
        out["broken_rate"] = (round(out["broken"] / out["limit_up"] * 100.0, 1)
                              if out["limit_up"] else 0.0)
    return out


def snapshot(day_iso: str, history: int = 20,
             today_override: dict | None = None) -> dict:
    """目标日市场温度 + 最近 history 个交易日温度序列。

    today_override 可传打板四池同源的目标日汇总（limit_up/sealed_up/broken/
    limit_down/max_board），只作用于目标日，不改变历史序列。
    """
    try:
        hist = max(5, min(int(history), 40))
    except (TypeError, ValueError):
        hist = 20
    try:
        actual, rows = _rows_for(day_iso, hist)
    except ValueError as exc:
        return {"available": False, "date": day_iso, "note": str(exc),
                "dimensions": [], "history": []}
    except Exception as exc:  # noqa: BLE001 - 单项失败降级，不拖垮大盘情绪接口
        return {"available": False, "date": day_iso,
                "note": f"市场温度计算失败：{type(exc).__name__}",
                "dimensions": [], "history": []}
    if not rows:
        return {"available": False, "date": day_iso, "note": "目标日及之前没有可用交易日",
                "dimensions": [], "history": []}

    rows = [dict(r) for r in rows]
    if today_override and rows[-1]["day"] == actual:
        rows[-1] = _apply_override(rows[-1], today_override)

    built = [_build_day(r) for r in rows]
    last = built[-1]
    if last["score"] is None:
        return {"available": False, "date": actual, "note": "目标日数据不足，无法计算市场温度",
                "dimensions": last["dimensions"], "history": []}
    prev = built[-2] if len(built) > 1 else None
    change = (round(last["score"] - prev["score"], 1)
              if prev and prev["score"] is not None else None)
    points = [{"day": b["day"], "score": b["score"], "grade": b["grade"],
               "grade_key": b["grade_key"]} for b in built if b["score"] is not None]
    return {
        "available": True,
        "date": last["day"],
        "score": last["score"],
        "grade": last["grade"],
        "grade_key": last["grade_key"],
        "summary": last["summary"],
        "change": change,
        "dimensions": last["dimensions"],
        "weights_covered": last["weights_covered"],
        "history": points,
        "rule": RULE_TEXT,
        "source": "本地日线 + 东方财富/腾讯指数历史 + 东方财富大盘资金流",
        "note": (
            "全部按目标日及之前数据计算，非实时行情；成交额按本地全市场日线合计，"
            "历史日的涨停/连板等按本地日线近似，当日与打板四池同源；"
            "单项不可用时按可用维度权重归一，不编造数值。"
        ),
    }
