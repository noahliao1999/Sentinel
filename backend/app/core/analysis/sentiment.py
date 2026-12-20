"""市场情绪周期与市场状态：只用本地真实日线计算。

给打板/龙头/出手决策一个"今天市场处在什么位置"的客观刻面：
- 涨停/跌停家数（封板口径按 board 阈值，见 market_rules）
- 炸板数/炸板率 = 触涨停但收盘没封住 / (封板 + 炸板)
- 昨日涨停今日平均溢价（昨封板股今日涨跌幅均值）
- 涨跌家数与宽度（上涨占比）
- 连板高度与连板梯队（1板/2板/3板+家数）
- 全市场等权指数与 MA20 相对位置 → regime on/off（供择时过滤与提示）

口径说明：全部为收盘后静态数据，不是实时行情；不含封单额（无逐笔数据）。
"""

from __future__ import annotations

from datetime import date

import pandas as pd

from ..market_rules import limit_status

STREAK_LOOKBACK = 15     # 连板高度最多往前数多少个交易日
RECENT_DEFAULT = 10


def _threshold_rows(group: pd.DataFrame, names: dict[str, str]):
    """返回当日 (涨幅, 代码, 触涨停, 触跌停, 封涨停, 封死跌停) 掩码。

    统一走 market_rules.limit_status：按昨收算出真实涨停价，最高价触及才算涨停、
    收盘封在涨停价才算封板；主板 ST 股价越过 5% 区间自动按 10% 档。避免旧的
    「涨幅≥4.8% 就算 ST 涨停」把只涨 5%~7% 的 ST 股误判成涨停/封板。
    """
    pct = pd.to_numeric(group["pct_chg"], errors="coerce").tolist()
    high = pd.to_numeric(group["high"], errors="coerce").tolist()
    low = pd.to_numeric(group["low"], errors="coerce").tolist()
    close = pd.to_numeric(group["close"], errors="coerce").tolist()
    codes = group["ts_code"].astype(str).tolist()
    if "pre_close" in group.columns:
        pre = pd.to_numeric(group["pre_close"], errors="coerce").tolist()
    else:
        pre = [None] * len(codes)
    hit_up, hit_down, sealed_up, sealed_down = [], [], [], []
    for i, code in enumerate(codes):
        if pd.isna(pre[i]) and pd.notna(pct[i]) and pd.notna(close[i]):
            # 缺昨收（合成测试/数据缺失）：用涨幅反推昨收，保证价格口径可用
            pre_i = close[i] / (1.0 + pct[i] / 100.0) if pct[i] > -100 else None
        else:
            pre_i = pre[i]
        st = limit_status(pre_i, high[i], low[i], close[i], code,
                          names.get(code, ""))
        hit_up.append(st["touch_up"])
        hit_down.append(st["touch_down"])
        sealed_up.append(st["sealed_up"])
        sealed_down.append(st["sealed_down"])
    return pct, codes, hit_up, hit_down, sealed_up, sealed_down


def _day_stats(group: pd.DataFrame, names: dict[str, str]) -> dict:
    pct, codes, hit_up, hit_down, sealed_up, sealed_down = _threshold_rows(group, names)
    n = len(codes)
    up = sum(1 for x in pct if x is not None and x == x and x > 0)
    down = sum(1 for x in pct if x is not None and x == x and x < 0)
    valid = up + down
    hits = sum(hit_up)
    sealed_u = sum(sealed_up)
    broken = hits - sealed_u
    return {
        "pct": pct,
        "codes": codes,
        "hit_up": hits,
        "sealed_up": sealed_u,
        "limit_down": sum(hit_down),
        "sealed_down": sum(sealed_down),
        "broken": broken,
        "broken_rate": round(broken / hits * 100.0, 1) if hits else 0.0,
        "up": up,
        "down": down,
        "breadth_pct": round(up / valid * 100.0, 1) if valid else 0.0,
        "avg_pct": round(sum(x for x in pct if x is not None and x == x) / n, 2) if n else 0.0,
        "sealed_up_codes": {c for c, s in zip(codes, sealed_up) if s},
    }


def _premium(today_stats: dict, prev_sealed: set[str]) -> float | None:
    """昨日封板股今日平均涨跌幅（%）；昨日无封板返回 None。"""
    if not prev_sealed:
        return None
    vals = []
    for code, pct in zip(today_stats["codes"], today_stats["pct"]):
        if code in prev_sealed and pct is not None and pct == pct:
            vals.append(pct)
    return round(sum(vals) / len(vals), 2) if vals else None


def _index_regime(days: list[date], daily_mean_pct: pd.Series,
                  ma_window: int = 20) -> dict:
    """全市场等权指数（起点 1.0）与 MA 位置 → regime。"""
    idx = (1.0 + daily_mean_pct / 100.0).cumprod()
    ma = idx.rolling(ma_window, min_periods=ma_window).mean()
    last_idx = float(idx.iloc[-1])
    last_ma = float(ma.iloc[-1]) if ma.notna().any() else float("nan")
    above = bool(last_ma == last_ma and last_idx > last_ma)
    val_n = len(idx)
    pct_5 = ((last_idx / float(idx.iloc[-6]) - 1.0) * 100.0) if val_n > 5 else 0.0
    pct_20 = ((last_idx / float(idx.iloc[-21]) - 1.0) * 100.0) if val_n > 20 else 0.0
    return {
        "equal_weight_index": round(last_idx, 4),
        "index_ma": round(last_ma, 4) if last_ma == last_ma else None,
        "ma_window": ma_window,
        "above_ma": above,
        "regime": "on" if above else "off",
        "index_5d_pct": round(pct_5, 2),
        "index_20d_pct": round(pct_20, 2),
    }


def compute(frame: pd.DataFrame, day: date, names: dict[str, str] | None = None,
            recent: int = RECENT_DEFAULT, ma_window: int = 20) -> dict:
    """计算 day 当日（及最近 recent 个交易日）的情绪指标与市场状态。

    frame 需含 ts_code/trade_date/high/low/close/pct_chg，且覆盖 day 之前足够历史
    （至少 ma_window + recent + STREAK_LOOKBACK 个交易日）以计算均线与连板。
    """
    if frame is None or frame.empty:
        raise ValueError("没有可用日线数据")
    if "pct_chg" not in frame.columns:
        raise ValueError("日线缺少涨跌幅字段，无法计算情绪指标")
    names = names or {}

    d = frame.copy()
    d["trade_date"] = pd.to_datetime(d["trade_date"]).dt.date
    days = sorted(d["trade_date"].dropna().unique().tolist())
    if not days:
        raise ValueError("日线数据为空")
    if day not in days:
        day = max(x for x in days if x <= day) if any(x <= day for x in days) else days[-1]

    by_day = {dt: g for dt, g in d.groupby("trade_date", sort=True)}
    # 等权指数：全区间每日全部股票涨跌幅均值
    daily_mean = d.groupby("trade_date")["pct_chg"].mean().reindex(days)

    day_idx = days.index(day)
    # 需要逐行统计的日期：最近 recent 天 + 各自连板回溯窗口 + 更早一天算昨日封板溢价。
    # 最近 recent 天里每一天都要能往前数满 STREAK_LOOKBACK 个交易日，否则
    # 历史连板高度会被截断（市场温度历史序列也直接复用这里的 max_board）。
    need_start = max(0, day_idx - recent + 1 - STREAK_LOOKBACK)
    need_days = days[need_start:day_idx + 1]
    stats_map = {dt: _day_stats(by_day[dt], names) for dt in need_days}
    sealed_by_day = {dt: stats_map[dt]["sealed_up_codes"] for dt in need_days}

    def _max_board_for(dt: date) -> tuple[int, dict]:
        """某日封板股的连板高度与梯队（只回看该日之前的封板记录，防未来函数）。"""
        idx = days.index(dt)
        prev_days = [x for x in days[max(0, idx - STREAK_LOOKBACK):idx] if x in sealed_by_day]
        dist = {"1": 0, "2": 0, "3+": 0}
        mx = 0
        for code in stats_map[dt]["sealed_up_codes"]:
            streak = 1
            for pd_ in reversed(prev_days):  # 从近到远
                if code in sealed_by_day[pd_]:
                    streak += 1
                else:
                    break
            mx = max(mx, streak)
            if streak == 1:
                dist["1"] += 1
            elif streak == 2:
                dist["2"] += 1
            else:
                dist["3+"] += 1
        return mx, dist

    # 最近 recent 个交易日的情绪序列（含当日）
    recent_list = []
    recent_start = max(0, day_idx - recent + 1)
    for i, dt in enumerate(days[recent_start:day_idx + 1]):
        st = stats_map[dt]
        pos = days.index(dt)
        prev_day = days[pos - 1] if pos > 0 else None
        prev_sealed = stats_map[prev_day]["sealed_up_codes"] if prev_day in stats_map else set()
        day_board, _ = _max_board_for(dt)
        recent_list.append({
            "day": dt.isoformat(),
            "limit_up": st["hit_up"],
            "sealed_up": st["sealed_up"],
            "limit_down": st["limit_down"],
            "broken": st["broken"],
            "broken_rate": st["broken_rate"],
            "premium_pct": _premium(st, prev_sealed),
            "up": st["up"],
            "down": st["down"],
            "breadth_pct": st["breadth_pct"],
            "avg_pct": st["avg_pct"],
            "max_board": day_board,
        })

    today = stats_map[day]
    prev_day = days[day_idx - 1] if day_idx > 0 else None
    prev_sealed = stats_map[prev_day]["sealed_up_codes"] if prev_day in stats_map else set()

    # 连板梯队：当日封板股往前数连续封板交易日
    max_board, board_dist = _max_board_for(day)

    regime = _index_regime(days[:day_idx + 1], daily_mean.iloc[:day_idx + 1], ma_window)
    premium = _premium(today, prev_sealed)

    # 大白话提示（规则透明，用户可自行判断）
    if not regime["above_ma"]:
        note = "等权指数在 MA{} 下方：弱势防守区，打板/追高胜率通常较差，优先控制仓位。".format(ma_window)
    elif max_board >= 5 and today["broken_rate"] >= 30:
        note = "连板高度高但炸板率上升：情绪偏热后的分歧期，追高位连板风险加大。"
    elif today["sealed_up"] >= 40 and today["broken_rate"] < 25 and today["breadth_pct"] < 35:
        note = "涨停多、封板率高但全市场多数下跌（宽度不足 35%）：资金抱团主线，只做强辨识度龙头，别碰杂毛。"
    elif today["sealed_up"] >= 40 and today["broken_rate"] < 25:
        note = "涨停家数多且封板率高：情绪回暖/偏强，可关注主线龙头，但仍需个股信号确认。"
    elif today["sealed_up"] <= 20 and (premium is not None and premium < 0):
        note = "涨停少、昨日涨停今日整体回落：情绪偏冰点，减少试错、等待修复。"
    else:
        note = "情绪中性：无极端信号，按个股策略与仓位纪律执行即可。"

    return {
        "date": day.isoformat(),
        "source": "local_daily",
        "note": "基于本地真实日线收盘后计算，非实时行情；炸板按触及涨停幅度但收盘未封板近似。",
        "limit_up": today["hit_up"],
        "sealed_up": today["sealed_up"],
        "limit_down": today["limit_down"],
        "sealed_down": today["sealed_down"],
        "broken": today["broken"],
        "broken_rate": today["broken_rate"],
        "premium_pct": premium,
        "up": today["up"],
        "down": today["down"],
        "breadth_pct": today["breadth_pct"],
        "avg_pct": today["avg_pct"],
        "max_board": max_board,
        "board_dist": board_dist,
        **regime,
        "regime_note": note,
        "recent": recent_list,
    }
