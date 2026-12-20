"""明日打板预演计划：基于目标交易日收盘后的真实数据，为下一交易日给出条件化操作预案。

定位：
- 输入全部来自目标日及之前：打板四池（涨停板）、昨日涨停今日追踪（今日已实现的
  整体与梯队赚钱效应）、市场温度、次日涨停经验概率（与 next_limit 同一口径）。
- 输出不是预测，而是「观察什么 → 什么情况 → 怎么做」的规则化预案：
  * 竞价观察点：高开区间阈值、竞价金额参考、板块联动、同梯队反馈、封板质量；
  * 三档情景（强势超预期 / 符合预期 / 低于预期），持仓与空仓分开给动作与仓位；
  * 关键价位：下一交易日涨停价、跌停价、昨收防守位、止损参考；
  * 风控提示与优先级（重点 / 观察 / 回避）。
- 阈值是经验参考，按连板高度、一字形态与涨跌幅档位（10/20/30cm、ST）调整；
  本模块不编造实时行情，竞价数据需在下一交易日自行观察。
"""

from __future__ import annotations

from datetime import date

from ..market_rules import limit_prices, limit_ratio
from . import limit_pools, limitup_track, market, market_temperature, next_limit

AUCTION_AMOUNT_RATIO = 0.05   # 竞价金额参考线：昨日成交额的 5%
BIAS_ORDER = {"focus": 0, "watch": 1, "avoid": 2}
BIAS_LABELS = {"focus": "重点", "watch": "观察", "avoid": "回避"}
GRADE_LABELS = {"strong": "强封", "normal": "一般", "weak": "弱封"}

MARKET_POSITION = {
    "ice": ("≤1成", "冰点：以空仓或 ≤1 成试错为主，只打低位首板强封"),
    "cool": ("≤2成", "偏冷：仓位 ≤1~2 成，优先首板与低位，谨慎高位接力"),
    "warm": ("≤3成", "活跃：仓位 2~3 成，可参与主线连板接力，严格止损"),
    "hot": ("≤2成", "过热：仓位 1~2 成，只做核心龙头，谨防高位分歧"),
}


def _f(value) -> float | None:
    try:
        x = float(value)
    except (TypeError, ValueError):
        return None
    return x if x == x else None


def _r1(value: float | None) -> float | None:
    return round(value, 1) if value is not None else None


def _r2(value: float | None) -> float | None:
    return round(value, 2) if value is not None else None


def _pct_text(v: float) -> str:
    return f"{v:+.1f}%"


# ---------------- 封板质量（口径与前端 limit_pool_logic.dart 一致） ----------------

def seal_ratio_pct(item: dict) -> float | None:
    """封单比（%）= 封单额 / 流通市值；封单额万元、流通市值亿元。"""
    fund = _f(item.get("fund_wan"))
    mv = _f(item.get("float_mv_yi"))
    if fund is None or mv is None or mv <= 0:
        return None
    return round(fund / (mv * 10000.0) * 100.0, 2)


def _first_minute(text) -> int | None:
    parts = str(text or "").strip().split(":")
    if len(parts) < 2:
        return None
    try:
        return int(parts[0]) * 60 + int(parts[1])
    except ValueError:
        return None


def seal_grade(item: dict) -> str:
    """强封/一般/弱封；东财字段全缺时返回空串（无法判断）。"""
    if item.get("one_word"):
        return "strong"
    ratio = seal_ratio_pct(item)
    open_times = _f(item.get("open_times"))
    open_times = int(open_times) if open_times is not None else None
    minute = _first_minute(item.get("first_time"))
    if ratio is None and open_times is None and minute is None:
        return ""
    if (open_times or 0) >= 3:
        return "weak"
    if ratio is not None and ratio < 0.5:
        return "weak"
    if minute is not None and minute >= 14 * 60:
        return "weak"
    if ratio is not None and ratio >= 2.0:
        return "strong"
    if (ratio is not None and ratio >= 1.0 and minute is not None
            and minute <= 10 * 60 and (open_times or 0) <= 1):
        return "strong"
    return "normal"


def _setup(item: dict) -> tuple[str, str, bool]:
    """定位标签与是否回封。"""
    boards = int(_f(item.get("boards")) or 1)
    one_word = bool(item.get("one_word"))
    grade = seal_grade(item)
    resume = (not one_word) and (
        int(_f(item.get("open_times")) or 0) > 0 or bool(item.get("t_word"))
    )
    if boards >= 3:
        key, label = ("one_word_high", "一字高标") if one_word else ("high_board", "高标连板")
    elif boards == 2:
        key, label = ("one_word_accel", "一字加速") if one_word else ("second_board", "二板接力")
    elif one_word:
        key, label = ("one_word_first", "一字首板")
    elif grade == "strong":
        key, label = ("first_strong", "首板强封")
    elif grade == "weak":
        key, label = ("first_weak", "首板弱封")
    else:
        key, label = ("first_board", "首板")
    return key, label, resume


def _thresholds(item: dict, ratio: float) -> tuple[float, float]:
    """竞价强/平阈值（%）：按连板高度与一字形态给基准，再按涨跌幅档位缩放。"""
    boards = int(_f(item.get("boards")) or 1)
    if item.get("one_word"):
        strong, neutral = 7.0, 1.0
    elif boards >= 3:
        strong, neutral = 5.0, 0.0
    elif boards == 2:
        strong, neutral = 4.0, -1.0
    else:
        strong, neutral = 3.0, -2.0
    scale = ratio / 0.10 if ratio and ratio > 0 else 1.0
    if scale != 1.0:
        strong = round(strong * scale, 1)
        neutral = round(neutral * scale, 1)
    return strong, neutral


def _industry_heat(limit_up: list[dict]) -> dict[str, dict]:
    agg: dict[str, dict] = {}
    for x in limit_up:
        ind = str(x.get("industry") or "").strip()
        if not ind:
            continue
        b = int(_f(x.get("boards")) or 1)
        cell = agg.setdefault(ind, {"count": 0, "max_boards": 0, "one_word": 0})
        cell["count"] += 1
        cell["max_boards"] = max(cell["max_boards"], b)
        if x.get("one_word"):
            cell["one_word"] += 1
    return agg


def _bucket_for(boards: int, track: dict) -> dict | None:
    key = "1" if boards <= 1 else ("2" if boards == 2 else "3+")
    for b in ((track.get("breakdown") or {}).get("boards") or []):
        if str(b.get("key")) == key:
            return b
    return None


def _market_context(pool: dict, track: dict, temp: dict) -> dict:
    sm = pool.get("summary") or {}
    tr = track.get("summary") or {}
    ladder = [
        {
            "key": b.get("key"), "label": b.get("label"), "total": b.get("total"),
            "promotion_rate": b.get("promotion_rate"), "avg_pct": b.get("avg_pct"),
            "avg_open_pct": b.get("avg_open_pct"), "red_rate": b.get("red_rate"),
        }
        for b in ((track.get("breakdown") or {}).get("boards") or [])
    ]
    t_ok = bool(temp.get("available"))
    grade_key = temp.get("grade_key") if t_ok else ""
    if t_ok and grade_key in MARKET_POSITION:
        cap, advice = MARKET_POSITION[grade_key]
    else:
        cap, advice = "≤1成", "市场温度缺失，按个股信号轻仓试错，严格止损"

    score = temp.get("score") if t_ok else None
    grade = temp.get("grade") if t_ok else "—"
    parts = []
    if score is not None:
        parts.append(f"市场温度 {score}·{grade}")
    parts.append(f"今日封板率 {sm.get('up_sealed_rate')}%")
    if track.get("available") and tr.get("avg_pct") is not None:
        parts.append(f"昨日涨停今日平均 {tr.get('avg_pct')}%、晋级率 {tr.get('promotion_rate')}%")
    summary = "；".join(parts) + f"。{advice}。"

    return {
        "temperature": {
            "available": t_ok, "score": score, "grade": grade,
            "grade_key": grade_key, "change": temp.get("change") if t_ok else None,
        },
        "limit_up": sm.get("limit_up"),
        "broken_up": sm.get("broken_up"),
        "seal_rate": sm.get("up_sealed_rate"),
        "max_board": sm.get("max_board"),
        "board_dist": sm.get("board_dist") or {},
        "one_word": sm.get("one_word"),
        "one_word_rate": sm.get("one_word_rate"),
        "prev_premium": {
            "available": bool(track.get("available")),
            "date": track.get("date"),
            "prev_date": track.get("prev_date"),
            "avg_pct": tr.get("avg_pct"),
            "avg_open_pct": tr.get("avg_open_pct"),
            "red_rate": tr.get("red_rate"),
            "promotion_rate": tr.get("promotion_rate"),
            "broken_rate": tr.get("broken_rate"),
            "limit_down_rate": tr.get("limit_down_rate"),
            "big_drop_rate": tr.get("big_drop_rate"),
        },
        "ladder": ladder,
        "position": {"cap": cap, "advice": advice},
        "summary": summary,
    }


def _position_map(bias: str, grade_key: str) -> tuple[str, str, str]:
    strong_cap, _advice = MARKET_POSITION.get(grade_key, ("≤1成", ""))
    if bias == "focus":
        return strong_cap, "≤1成", "0成"
    if bias == "watch":
        return "≤1成", "0~1成", "0成"
    return "0成（只观察）", "0成", "0成"


def _cap_pct(bias: str, grade_key: str) -> int:
    """单选该标的的仓位上限（占总资产百分比整数，20 表示 2 成）：与强势档一致。"""
    if bias == "focus":
        return {"ice": 10, "cool": 20, "warm": 30, "hot": 20}.get(grade_key, 10)
    if bias == "watch":
        return 10
    return 0


def _score(item: dict, grade: str, odds: dict | None, temp: dict,
           bucket: dict | None, heat: dict | None, market_max_board: int) -> tuple[int, str]:
    """综合评分 → 优先级：重点（focus）/ 观察（watch）/ 回避（avoid）。"""
    score = 0
    if grade == "strong":
        score += 2
    elif grade == "weak":
        score -= 2

    if odds and odds.get("available"):
        diff = (float(odds["prob_pct"]) - float(odds["base_rate_pct"])) / 100.0
        if diff >= 0.08:
            score += 2
        elif diff >= 0.02:
            score += 1
        elif diff <= -0.08:
            score -= 2
        elif diff <= -0.02:
            score -= 1

    t_score = temp.get("score") if temp.get("available") else None
    if t_score is not None:
        if t_score >= 60:
            score += 1
        elif t_score < 30:
            score -= 2

    if bucket and int(bucket.get("total") or 0) >= 3 and bucket.get("promotion_rate") is not None:
        promo = float(bucket["promotion_rate"])
        if promo >= 35:
            score += 1
        elif promo <= 15:
            score -= 1

    boards = int(_f(item.get("boards")) or 1)
    if heat and heat.get("count", 0) >= 3:
        score += 1
        if heat.get("max_boards") == boards:
            score += 1
    if market_max_board and boards == market_max_board and boards >= 2:
        score += 1
    if item.get("one_word"):
        score += 1
    if grade == "weak" and boards >= 2:
        score -= 2

    if score >= 4:
        bias = "focus"
    elif score >= 0:
        bias = "watch"
    else:
        bias = "avoid"
    return score, bias


def _trim_odds(odds: dict | None) -> dict:
    if not odds or not odds.get("available"):
        return {"available": False,
                "note": (odds or {}).get("note", "暂无历史封板样本")}
    return {
        "available": True,
        "prob_pct": odds.get("prob_pct"),
        "raw_rate_pct": odds.get("raw_rate_pct"),
        "base_rate_pct": odds.get("base_rate_pct"),
        "sample_count": odds.get("sample_count"),
        "level": odds.get("level"),
        "ci_low_pct": odds.get("ci_low_pct"),
        "ci_high_pct": odds.get("ci_high_pct"),
        "sample_warning": bool(odds.get("sample_warning")),
    }


def _build_plan(item: dict, ctx: dict, odds: dict | None, heat: dict | None) -> dict:
    name = str(item.get("name") or "")
    ts_code = str(item.get("ts_code") or "").strip()
    code6 = str(item.get("code") or ts_code.split(".")[0])
    close = _f(item.get("close"))
    boards = int(_f(item.get("boards")) or 1)
    one_word = bool(item.get("one_word"))
    t_word = bool(item.get("t_word"))
    open_times = _f(item.get("open_times"))
    open_times = int(open_times) if open_times is not None else None
    amount_wan = _f(item.get("amount_wan"))
    float_mv = _f(item.get("float_mv_yi"))
    industry = str(item.get("industry") or "").strip()
    ratio = limit_ratio(ts_code, name)
    ratio_pct = round(ratio * 100.0, 1)

    prices = limit_prices(close, ts_code, name) if close else None
    up_price, down_price = prices if prices else (None, None)
    stop_pct = -8.0 if ratio >= 0.20 else -5.0
    stop_loss = round(close * (1.0 + stop_pct / 100.0), 2) if close else None

    setup_key, setup_label, resume = _setup(item)
    grade = seal_grade(item)
    grade_label = GRADE_LABELS.get(grade, "")
    seal_ratio = seal_ratio_pct(item)
    strong_open, neutral_open = _thresholds(item, ratio)

    temp = ctx["temperature"]
    track = ctx["track_meta"]
    tr_sum = track.get("summary") or {}
    bucket = _bucket_for(boards, track)
    score, bias = _score(item, grade, odds, temp, bucket, heat,
                         int(ctx.get("max_board") or 0))
    strong_pos, neutral_pos, weak_pos = _position_map(bias, str(temp.get("grade_key") or ""))

    ref_amount = round(amount_wan * AUCTION_AMOUNT_RATIO, 1) if amount_wan else None
    promo = tr_sum.get("promotion_rate")
    avg_open = tr_sum.get("avg_open_pct")
    avg_pct = tr_sum.get("avg_pct")

    # ---- 竞价观察点 ----
    watch = [
        {
            "label": "竞价涨幅",
            "detail": (f"高开 ≥ {_pct_text(strong_open)} 为强；"
                       f"{_pct_text(neutral_open)} ~ {_pct_text(strong_open)} 为平；"
                       f"< {_pct_text(neutral_open)} 为弱"),
        },
        {
            "label": "竞价金额",
            "detail": (f"≥ {ref_amount:.0f} 万（昨日成交额的 5%）为量能达标；"
                       "缩量高开谨防冲高回落")
            if ref_amount else "较昨日竞价放大为佳；缩量高开谨防冲高回落",
        },
    ]
    if industry:
        if heat and heat.get("count", 0) >= 2:
            watch.append({
                "label": "板块联动",
                "detail": (f"{industry} 今日涨停 {heat['count']} 只、最高 "
                           f"{heat['max_boards']} 板，观察同板块个股竞价是否同步高开"),
            })
        else:
            watch.append({
                "label": "板块联动",
                "detail": f"{industry} 今日仅 1 只涨停，缺乏板块共振，需个股自身更强",
            })
    else:
        watch.append({"label": "板块联动", "detail": "观察同板块龙头竞价是否同步高开"})

    if bucket and bucket.get("promotion_rate") is not None:
        b_open = bucket.get("avg_open_pct")
        b_pct = bucket.get("avg_pct")
        watch.append({
            "label": "同梯队",
            "detail": (f"昨日{bucket.get('label')} {bucket.get('total')} 只今日已实现："
                       f"晋级率 {bucket.get('promotion_rate')}%"
                       + (f"、平均开盘 {b_open}%" if b_open is not None else "")
                       + (f"、平均涨幅 {b_pct}%" if b_pct is not None else "")),
        })
    elif track.get("available") and promo is not None:
        watch.append({
            "label": "同梯队",
            "detail": (f"昨日涨停今日已实现：晋级率 {promo}%"
                       + (f"、平均开盘 {avg_open}%" if avg_open is not None else "")
                       + (f"、平均涨幅 {avg_pct}%" if avg_pct is not None else "")),
        })

    if one_word:
        watch.append({"label": "封板质量",
                      "detail": "一字板：竞价若继续一字则买不到，重点看开板换手后能否回封"})
    elif open_times is not None and open_times >= 2:
        watch.append({"label": "封板质量",
                      "detail": f"今日开板 {open_times} 次，次日竞价看分歧是否收敛"})
    elif seal_ratio is not None:
        watch.append({"label": "封板质量",
                      "detail": (f"今日封单比 {seal_ratio:.2f}%（{grade_label or '—'}），"
                                 "竞价后封单明显减少需警惕")})
    else:
        watch.append({"label": "封板质量", "detail": "留意竞价后封单与承接强度"})

    # ---- 三档情景：什么情况 → 持仓怎么做 / 空仓怎么做 ----
    avoid = bias == "avoid"
    strong_cond = f"竞价高开 ≥ {_pct_text(strong_open)}"
    if ref_amount:
        strong_cond += f"、竞价额 ≥ {ref_amount:.0f} 万"
    strong_cond += "，且同板块未集体低开"
    if one_word:
        strong_cond += "（或继续一字封死）"

    weak_cond = f"竞价 < {_pct_text(neutral_open)} 或竞价缩量、同板块集体低开"
    if one_word:
        weak_cond = f"竞价 < {_pct_text(neutral_open)}（一字开板）或同板块集体低开"

    stop_text = (f"跌破 {stop_loss:.2f} 元（{stop_pct:.0f}%）止损，不补仓"
                 if stop_loss is not None
                 else f"跌破 {stop_pct:.0f}% 止损，不补仓")

    scenarios = [
        {
            "key": "strong", "label": "强势超预期", "condition": strong_cond,
            "hold": "继续持有：封板不动；冲高后放量开板且 15 分钟内不回封，减半仓",
            "entry": ("回避：仅作情绪观察，不参与接力" if avoid else
                      "不追缩量一字/秒板；等开板换手后回封确认，或放量突破分时前高再打板"),
            "position": strong_pos,
        },
        {
            "key": "neutral", "label": "符合预期",
            "condition": (f"竞价在 {_pct_text(neutral_open)} ~ {_pct_text(strong_open)}"
                          "（平开/小幅高开），量能一般"),
            "hold": "持有观察：开盘不破昨收可继续拿；跌破分时均线且放量走弱减仓",
            "entry": ("回避：仅作情绪观察，不参与接力" if avoid else
                      "观察开盘 30 分钟能否分歧转一致（放量上攻或回封）再轻仓；冲高回落不接"),
            "position": neutral_pos,
        },
        {
            "key": "weak", "label": "低于预期", "condition": weak_cond,
            "hold": f"竞价或开盘反抽减仓/离场；{stop_text}",
            "entry": "放弃，不抄底、不接飞刀",
            "position": weak_pos,
        },
    ]

    levels = {
        "prev_close": close,
        "limit_up": up_price,
        "limit_down": down_price,
        "defense": close,
        "stop_loss": stop_loss,
        "stop_pct": stop_pct,
        "limit_ratio_pct": ratio_pct,
    }

    # ---- 风控提示 ----
    risks: list[str] = []
    t_score = temp.get("score")
    t_grade = temp.get("grade")
    if temp.get("available") and t_score is not None:
        if t_score < 30:
            risks.append(f"市场温度 {t_score}·{t_grade}，情绪低迷，打板胜率下降，严控仓位")
        elif t_score >= 85:
            risks.append(f"市场温度 {t_score}·{t_grade}，情绪过热，谨防高位分歧与兑现")
    if grade == "weak":
        risks.append("今日封板偏弱（开板多/封单薄/尾盘才封），次日低开或再炸板风险高")
    if open_times is not None and open_times >= 3:
        risks.append(f"今日开板 {open_times} 次，分歧大，次日需观察竞价是否收敛")
    if one_word:
        risks.append("一字板次日多高开，买点需等开板换手回封，谨防冲高回落")
    if (boards >= 3 and bucket and bucket.get("promotion_rate") is not None
            and float(bucket["promotion_rate"]) <= 20):
        risks.append(f"昨日{bucket.get('label')} {bucket.get('total')} 只晋级率仅 "
                     f"{bucket.get('promotion_rate')}%，高位接力赔率不佳")
    if ratio >= 0.20:
        risks.append(f"{ratio_pct:.0f}cm 品种波动与回撤更大，仓位需减半")
    if float_mv is not None and float_mv >= 200:
        risks.append(f"流通市值 {float_mv:.0f} 亿偏大，需要更多资金承接")
    elif float_mv is not None and float_mv <= 30:
        risks.append(f"流通市值 {float_mv:.1f} 亿偏小，易急涨急跌")
    trimmed = _trim_odds(odds)
    if trimmed.get("available") and trimmed.get("sample_warning"):
        risks.append(f"次日再封概率样本仅 {trimmed.get('sample_count')} 例，参考性有限")
    if not risks:
        risks.append("按计划执行，竞价不及预期即放弃，不临盘加戏")

    if bias == "focus":
        summary = (f"{setup_label}·重点跟踪：竞价 ≥ {_pct_text(strong_open)} 且量能达标"
                   f"可等回封确认，< {_pct_text(neutral_open)} 放弃")
    elif bias == "watch":
        summary = (f"{setup_label}·观察：竞价 {_pct_text(neutral_open)} ~ "
                   f"{_pct_text(strong_open)} 且量价配合再轻仓，低开不参与")
    else:
        summary = f"{setup_label}·回避：封板或环境偏弱，仅作情绪观察，不参与接力"

    stat = str(item.get("stat") or "").strip()
    if not stat:
        stat = f"{boards}板"

    return {
        "code": code6,
        "ts_code": ts_code,
        "name": name,
        "industry": industry,
        "close": _r2(close),
        "boards": boards,
        "stat": stat,
        "one_word": one_word,
        "t_word": t_word,
        "resume": resume,
        "open_times": open_times,
        "first_time": str(item.get("first_time") or ""),
        "last_time": str(item.get("last_time") or ""),
        "fund_wan": _r1(_f(item.get("fund_wan"))),
        "seal_ratio_pct": seal_ratio,
        "float_mv_yi": _r2(float_mv),
        "turnover_rate": _r2(_f(item.get("turnover_rate"))),
        "amount_wan": _r1(amount_wan),
        "seal_grade": grade,
        "seal_grade_label": grade_label,
        "setup": setup_key,
        "setup_label": setup_label,
        "bias": bias,
        "bias_label": BIAS_LABELS[bias],
        "max_position_pct": _cap_pct(bias, str(temp.get("grade_key") or "")),
        "max_position_text": strong_pos,
        "score": score,
        "summary": summary,
        "auction": {
            "strong_open_pct": strong_open,
            "neutral_open_pct": neutral_open,
            "ref_amount_wan": ref_amount,
            "watch": watch,
        },
        "scenarios": scenarios,
        "levels": levels,
        "odds": trimmed,
        "risks": risks[:6],
    }


def playbook(day: date, refresh: bool = False) -> dict:
    """目标交易日收盘后 → 下一交易日打板预演计划（全涨停池 + 市场环境）。"""
    days = market.available_trading_days()
    if not days:
        return {"available": False, "note": "本地暂无日线数据，请先拉取",
                "plans": [], "market": {}, "date": None}
    day_iso = day.isoformat()
    if day_iso not in days:
        earlier = [d for d in days if d <= day_iso]
        if not earlier:
            return {"available": False, "note": "本地没有该日期之前的行情数据",
                    "plans": [], "market": {}, "date": None}
        day_iso = earlier[-1]
    target = date.fromisoformat(day_iso)

    pool = limit_pools.pools(target, refresh=refresh)
    limit_up = pool.get("limit_up") or []
    note = (
        "预演计划基于所选交易日收盘后的真实数据（涨停池、昨日涨停今日追踪、市场温度、"
        "次日涨停历史经验概率），为下一交易日给出条件化预案；阈值是经验参考，"
        "不是预测也不构成投资建议，竞价数据请在下一交易日盘中自行观察。"
    )
    if not limit_up:
        return {"available": False, "date": day_iso, "source": pool.get("source"),
                "from_eastmoney": pool.get("source") == "eastmoney",
                "note": "所选交易日涨停板为空，无法生成预演计划", "plans": [],
                "market": {}}

    try:
        track = limitup_track.track(target, history=1, refresh=refresh)
    except Exception:
        track = {"available": False, "summary": {}, "breakdown": {}, "note": "昨日追踪暂不可用"}

    sm = pool.get("summary") or {}
    override = None
    try:
        keys = ("limit_up", "broken_up", "limit_down", "broken_down", "max_board")
        if all(sm.get(k) is not None for k in keys):
            override = {
                "limit_up": int(sm["limit_up"]) + int(sm["broken_up"]),
                "sealed_up": int(sm["limit_up"]),
                "broken": int(sm["broken_up"]),
                "limit_down": int(sm["limit_down"]) + int(sm["broken_down"]),
                "max_board": int(sm["max_board"]),
            }
    except (TypeError, ValueError):
        override = None
    try:
        temp = market_temperature.snapshot(day_iso, history=5, today_override=override)
    except Exception:
        temp = {"available": False, "note": "市场温度暂不可用"}

    ctx = _market_context(pool, track, temp)
    ctx["track_meta"] = track
    ctx["max_board"] = sm.get("max_board") or 0
    heat_map = _industry_heat(limit_up)

    codes = [str(x.get("ts_code") or "").strip() for x in limit_up]
    codes = [c for c in codes if c]
    odds_map: dict[str, dict] = {}
    try:
        df = next_limit._table(day_iso, 420)
        if not df.empty and codes:
            odds_map = next_limit.odds_batch(df, codes, day_iso)
    except Exception:
        odds_map = {}

    plans = []
    for x in limit_up:
        ts_code = str(x.get("ts_code") or "").strip()
        if "." not in ts_code:
            ts_code = limit_pools._to_ts_code(x.get("code") or ts_code)
        item = dict(x)
        item["ts_code"] = ts_code
        ind = str(item.get("industry") or "").strip()
        plans.append(_build_plan(item, ctx, odds_map.get(ts_code), heat_map.get(ind)))

    plans.sort(key=lambda p: (
        BIAS_ORDER.get(p["bias"], 3),
        -int(p.get("score") or 0),
        -int(p.get("boards") or 1),
        -float((p.get("odds") or {}).get("prob_pct") or 0.0),
        p.get("code") or "",
    ))

    src = pool.get("source") or "local_daily"
    counts = {k: sum(1 for p in plans if p["bias"] == k) for k in ("focus", "watch", "avoid")}
    ctx.pop("track_meta", None)
    ctx.pop("max_board", None)
    return {
        "available": True,
        "date": day_iso,
        "next_label": "下一交易日",
        "source": src,
        "from_eastmoney": src == "eastmoney",
        "note": note,
        "market": ctx,
        "counts": counts,
        "plans": plans,
    }
