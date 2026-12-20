"""量化选股（下一交易日关注池）：每天收盘后，用定好的策略筛出下一交易日要关注的票。

定位区分：
- 本模块回答「下一个交易日要看哪几只票、参考价位在哪」——日常选股主功能；
- 回测（backtest）只用来验证这套策略是否合理，不是每天要做的事；
- 出手胜率（signal_odds）回答「这只票历史上同类信号赢面多大」，本模块直接复用它的统计。

口径（与选股/回测/出手胜率完全一致）：
- 候选 = 目标日通过 screen_batch.passed_set 的票（目标日默认最新交易日收盘）；
- 历史胜率/期望等统计直接取 signal_odds.analyze 结果，不含目标日当天（结果未知）；
- 「关注池」= 重点 + 关注；初筛通过但历史赢面不达标的归入「观察」，不纳入关注池。
- 关注等级为透明规则，不引入黑箱打分：
  · 目标日涨停封板 → 观察（次日很难按收盘价买到）；
  · 历史样本不足（< MIN_SAMPLES）→ 观察；
  · 重点：样本≥8 次、胜率≥60%、单笔期望>0、盈亏比≥1.2（或全胜）、
    且胜率 95% 置信下界≥50%，市场环境允许 → 重点；
  · 赢面达到重点标准但择时未走强 → 关注（降一档）；
  · 关注：样本≥MIN_SAMPLES、胜率≥50%、单笔期望>0、置信下界≥40%；
  · 其余（胜率偏低 / 期望为负 / 置信下界不足）→ 观察。
- 注意：本地日线不含量比/换手率，策略里「有没有人买」一关未参与否决，初筛偏宽，
  因此必须用历史同类信号赢面（含置信下界）把名单收敛。
- 参考价位：买入参考价 = 目标日收盘价（策略本身是尾盘买入），止损/止盈按当前风控参数
  从参考价推算；支撑/压力按当前价格参数取近 N 日低/高点。非实时行情，不构成投资建议。
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date

import pandas as pd

from ..backtest.adjust import with_adjusted
from ..market_rules import limit_status
from ..strategy.params import StrategyParams
from ..strategy.regime import regime_map
from . import signal_odds

GRADE_FOCUS = "focus"
GRADE_WATCH = "watch"
GRADE_OBSERVE = "observe"
GRADE_TEXT = {GRADE_FOCUS: "重点", GRADE_WATCH: "关注", GRADE_OBSERVE: "观察"}
_GRADE_ORDER = {GRADE_FOCUS: 0, GRADE_WATCH: 1, GRADE_OBSERVE: 2}

# 定级门槛（收紧口径：把「初筛通过」收敛成真正值得看的关注池）
FOCUS_MIN_SAMPLES = 8      # 重点至少 8 次历史同类信号
FOCUS_MIN_CI_LOW = 50.0    # 重点：胜率 95% 置信下界 ≥50%
WATCH_MIN_CI_LOW = 40.0    # 关注：胜率 95% 置信下界 ≥40%


@dataclass
class WatchLevels:
    """统一的参考价位口径（按当前策略参数，以目标日收盘价为参考成本）。"""

    entry_note: str
    stop_loss_pct: float
    take_profit_pct: float
    trailing_stop_pct: float
    max_hold_days: int
    position_size_pct: float
    exit_on_support_break: bool
    support_window: int
    resistance_window: int
    ma_window: int
    gain_window: int
    drawdown_window: int
    min_amount_wan: float


@dataclass
class WatchItem:
    ts_code: str
    name: str
    industry: str
    close: float
    pct_chg: float | None
    amount_wan: float | None
    # 位置画像（复权价计算，与筛选口径一致）
    drawdown_pct: float | None      # 距区间高点回撤（正数）
    gain_pct: float | None          # 近 gain_window 日涨幅
    ma_value: float | None          # 原始价位的均线值
    ma_dev_pct: float | None        # 收盘相对均线偏离
    # 关键价位（原始价位）
    support: float | None
    resistance: float | None
    stop_price: float | None        # 参考止损价
    take_price: float | None        # 参考止盈价
    sealed_up: bool                 # 目标日是否涨停封板
    # 历史同类信号统计（来自 signal_odds）
    signal_count: int
    win_rate_pct: float
    win_rate_ci_low_pct: float
    win_rate_ci_high_pct: float
    expectancy_pct: float
    avg_return_pct: float
    profit_factor: float | None
    avg_hold_days: float
    sample_warning: bool
    # 结论
    grade: str
    grade_text: str
    grade_reason: str
    reasons: list[str] = field(default_factory=list)


@dataclass
class WatchlistResult:
    as_of: date
    lookback_start: date
    lookback_end: date
    min_samples: int
    regime_enabled: bool
    regime_ok: bool
    regime_ma_window: int
    regime_note: str
    levels: WatchLevels
    items: list[WatchItem]
    counts: dict = field(default_factory=dict)
    baseline_win_rate_pct: float = 0.0
    baseline_count: int = 0
    baseline_expectancy_pct: float = 0.0
    note: str = ""


def _strong_signal(*, signal_count: int, win_rate_pct: float,
                   profit_factor: float | None, expectancy_pct: float,
                   win_rate_ci_low_pct: float) -> bool:
    """是否达到重点标准：样本够、胜率够、期望为正、盈亏比合格且置信下界够高。"""
    return (
        signal_count >= FOCUS_MIN_SAMPLES
        and win_rate_pct >= 60
        and expectancy_pct > 0
        and (profit_factor is None or profit_factor >= 1.2)
        and win_rate_ci_low_pct >= FOCUS_MIN_CI_LOW
    )


def _decent_signal(*, win_rate_pct: float, expectancy_pct: float,
                   win_rate_ci_low_pct: float) -> bool:
    """是否达到关注标准：胜率过半、期望为正、置信下界不低于门槛。"""
    return (
        win_rate_pct >= 50
        and expectancy_pct > 0
        and win_rate_ci_low_pct >= WATCH_MIN_CI_LOW
    )


def _signed(v: float) -> str:
    return f"{v:+.1f}%"


def grade_for(*, sealed_up: bool, sample_warning: bool, win_rate_pct: float,
              profit_factor: float | None, regime_ok: bool,
              signal_count: int, min_samples: int,
              win_rate_ci_low_pct: float = 0.0,
              expectancy_pct: float = 0.0) -> tuple[str, str]:
    """透明定级规则：返回 (等级, 大白话原因)。不引入黑箱打分。"""
    if sealed_up:
        return GRADE_OBSERVE, "今日涨停封板，次日很难按收盘价买到，先观察"
    if sample_warning:
        return GRADE_OBSERVE, (f"历史同类信号只有 {signal_count} 次"
                               f"（少于 {min_samples} 次），样本不足只作观察")
    strong = _strong_signal(
        signal_count=signal_count, win_rate_pct=win_rate_pct,
        profit_factor=profit_factor, expectancy_pct=expectancy_pct,
        win_rate_ci_low_pct=win_rate_ci_low_pct,
    )
    if strong and regime_ok:
        return GRADE_FOCUS, (
            f"历史同类信号 {signal_count} 次、胜率 {win_rate_pct:.0f}%"
            f"（置信下界 {win_rate_ci_low_pct:.0f}%）、单笔期望 {expectancy_pct:+.1f}%，"
            "赢面较高且样本充足，市场环境允许出手"
        )
    if strong:
        return GRADE_WATCH, (
            f"历史同类信号 {signal_count} 次、胜率 {win_rate_pct:.0f}% 达标，"
            "但大盘择时未走强，按策略降为关注"
        )
    if signal_count < FOCUS_MIN_SAMPLES and win_rate_pct >= 60:
        return GRADE_WATCH, (
            f"历史同类信号只有 {signal_count} 次（重点需至少 {FOCUS_MIN_SAMPLES} 次），"
            "赢面看似不错但样本不够，先降为关注"
        )
    if win_rate_ci_low_pct < WATCH_MIN_CI_LOW and win_rate_pct >= 50:
        return GRADE_OBSERVE, (
            f"历史胜率 {win_rate_pct:.0f}% 但 95% 置信下界只有 {win_rate_ci_low_pct:.0f}%"
            f"（低于 {WATCH_MIN_CI_LOW:.0f}%），赢面不确定，只作观察"
        )
    if expectancy_pct <= 0:
        return GRADE_OBSERVE, (
            f"历史单笔期望 {expectancy_pct:+.1f}% 不为正，赢面不足以出手，只作观察"
        )
    if _decent_signal(win_rate_pct=win_rate_pct, expectancy_pct=expectancy_pct,
                      win_rate_ci_low_pct=win_rate_ci_low_pct):
        return GRADE_WATCH, (
            f"历史同类信号 {signal_count} 次、胜率 {win_rate_pct:.0f}%、"
            f"单笔期望 {expectancy_pct:+.1f}%，赢面一般（置信下界未到重点的 "
            f"{FOCUS_MIN_CI_LOW:.0f}%），列为关注"
        )
    return GRADE_OBSERVE, (
        f"历史同类信号 {signal_count} 次、胜率 {win_rate_pct:.0f}%、"
        f"单笔期望 {expectancy_pct:+.1f}%，赢面偏低，只作观察"
    )


def _levels(params: StrategyParams) -> WatchLevels:
    risk = params.risk
    return WatchLevels(
        entry_note="参考买入价 = 筛选日收盘价（策略按尾盘信号买入）；次日高开过多不追，低开破止损放弃",
        stop_loss_pct=risk.stop_loss_pct,
        take_profit_pct=risk.take_profit_pct,
        trailing_stop_pct=risk.trailing_stop_pct,
        max_hold_days=risk.max_hold_days,
        position_size_pct=risk.position_size_pct,
        exit_on_support_break=params.price.exit_on_support_break,
        support_window=params.price.support_window,
        resistance_window=params.price.resistance_window,
        ma_window=params.trend.ma_window,
        gain_window=params.position.gain_window,
        drawdown_window=params.position.drawdown_window,
        min_amount_wan=params.universe.min_amount_wan,
    )


def build(data: pd.DataFrame, target_day: date,
          params: StrategyParams | None = None,
          names: dict[str, str] | None = None,
          industries: dict[str, str] | None = None) -> WatchlistResult:
    """计算目标日的下一交易日关注池。

    data: 全市场日线（ts_code, trade_date, open, high, low, close, pre_close, pct_chg, amount）。
    target_day: 筛选日（通常是本地最新交易日收盘）；只为下一交易日服务，不用目标日之后数据。
    """
    params = params or StrategyParams()
    names = names or {}
    industries = industries or {}
    levels = _levels(params)

    # 市场环境（择时开关）：只用截至目标日的数据，与回测 regime_map 同口径
    regime_enabled = bool(params.universe.regime_filter)
    regime_ok = True
    regime_note = "未启用大盘择时（策略参数里的「大盘择时」为关）"
    if regime_enabled:
        rmap = regime_map(data, params.universe.regime_ma_window)
        if not rmap:
            regime_note = "行情缺少涨跌幅字段，大盘择时未生效（不拦单）"
        elif target_day in rmap:
            regime_ok = bool(rmap[target_day])
            regime_note = (
                f"全市场等权指数在 MA{params.universe.regime_ma_window} 上方，允许按策略出手"
                if regime_ok else
                f"全市场等权指数在 MA{params.universe.regime_ma_window} 下方，按策略应空仓等待"
            )
        else:
            regime_ok = False
            regime_note = "目标日数据不足，择时按未走强处理（保守）"

    base = signal_odds.analyze(data, target_day, params, names=names)
    stats = {c.ts_code: c for c in base.candidates}
    empty = WatchlistResult(
        as_of=target_day,
        lookback_start=base.lookback_start,
        lookback_end=base.lookback_end,
        min_samples=base.min_samples,
        regime_enabled=regime_enabled,
        regime_ok=regime_ok,
        regime_ma_window=params.universe.regime_ma_window,
        regime_note=regime_note,
        levels=levels,
        items=[],
        counts={"total": 0, "focus": 0, "watch": 0, "observe": 0, "solid": 0, "pool": 0},
        baseline_win_rate_pct=base.baseline_win_rate_pct,
        baseline_count=base.baseline_count,
        baseline_expectancy_pct=base.baseline_expectancy_pct,
    )
    if not stats:
        empty.note = "目标日没有通过策略筛选的票：要么市场里暂时没有符合条件的机会，要么参数过严。"
        return empty

    # 画像所需列：只对候选股子集做复权（全量复权在 3 年数据上要多花几秒）
    # 复权价算位置，原始价做价位；lead_target 只保留到目标日，防未来
    d = pd.to_datetime(data["trade_date"])
    sub_raw = data[(d <= pd.Timestamp(target_day)) & data["ts_code"].isin(stats)].copy()
    sub = with_adjusted(sub_raw)
    sub["trade_date"] = pd.to_datetime(sub["trade_date"]).dt.date
    dd_window = params.position.drawdown_window
    gain_window = params.position.gain_window
    ma_window = params.trend.ma_window
    support_window = params.price.support_window
    resistance_window = params.price.resistance_window

    items: list[WatchItem] = []
    for code, g in sub.groupby("ts_code", sort=False):
        g = g.sort_values("trade_date", kind="mergesort")
        if g["trade_date"].iloc[-1] != target_day:
            continue  # 目标日停牌：不进关注池
        c = stats[code]
        row = g.iloc[-1]
        name = names.get(code, "")
        adj_close = pd.to_numeric(g["adj_close"], errors="coerce").to_numpy(dtype=float)
        adj_high = pd.to_numeric(g["adj_high"], errors="coerce").to_numpy(dtype=float)
        factor = float(row.get("adj_factor", 1.0) or 1.0)
        if not factor or factor <= 0:
            factor = 1.0
        last_adj_close = adj_close[-1] if len(adj_close) else float("nan")
        last_adj_high = adj_high[-1] if len(adj_high) else float("nan")

        ma_value: float | None = None
        ma_dev: float | None = None
        if len(adj_close) >= ma_window and ma_window > 0:
            ma_adj = float(adj_close[-ma_window:].mean())
            if ma_adj > 0:
                ma_value = round(ma_adj / factor, 2)
                ma_dev = round((last_adj_close - ma_adj) / ma_adj * 100.0, 2)

        peak = float(adj_high.max() if dd_window <= 0
                     else adj_high[-dd_window:].max())
        drawdown = round((peak - last_adj_high) / peak * 100.0, 2) if peak > 0 else None

        k = gain_window - 1
        if k <= 0:
            gain = 0.0
        elif len(adj_close) > k and adj_close[-1 - k] > 0:
            gain = (last_adj_close / adj_close[-1 - k] - 1.0) * 100.0
        else:
            gain = None

        orig_low = pd.to_numeric(g["low"], errors="coerce").to_numpy(dtype=float)
        orig_high = pd.to_numeric(g["high"], errors="coerce").to_numpy(dtype=float)
        support = (round(float(orig_low[-support_window:].min()), 2)
                   if len(orig_low) >= 1 and support_window > 0 else None)
        resistance = (round(float(orig_high[-resistance_window:].max()), 2)
                      if len(orig_high) >= 1 and resistance_window > 0 else None)
        if support is not None and not (support > 0):
            support = None
        if resistance is not None and not (resistance > 0):
            resistance = None

        close = round(float(row["close"]), 2)
        pct_raw = row.get("pct_chg")
        try:
            pct = round(float(pct_raw), 2) if pct_raw == pct_raw else None
        except (TypeError, ValueError):
            pct = None
        amt_raw = row.get("amount")
        try:
            amount_wan = round(float(amt_raw) / 10.0, 1) if amt_raw == amt_raw else None
        except (TypeError, ValueError):
            amount_wan = None

        status = limit_status(row.get("pre_close"), row.get("high"), row.get("low"),
                              row.get("close"), code, name, row.get("open"))
        sealed_up = bool(status.get("sealed_up"))

        # 透明规则定级
        grade, grade_reason = grade_for(
            sealed_up=sealed_up,
            sample_warning=c.sample_warning,
            win_rate_pct=c.win_rate_pct,
            profit_factor=c.profit_factor,
            regime_ok=regime_ok,
            signal_count=c.signal_count,
            min_samples=base.min_samples,
            win_rate_ci_low_pct=c.win_rate_ci_low_pct,
            expectancy_pct=c.expectancy_pct,
        )

        pf = c.profit_factor
        reasons: list[str] = []
        if drawdown is not None:
            scope = f"近{dd_window}日" if dd_window > 0 else "历史"
            reasons.append(f"较{scope}高点回撤 {drawdown:.1f}%")
        if gain is not None:
            reasons.append(f"近{gain_window}日涨跌 {_signed(gain)}")
        if ma_dev is not None:
            reasons.append(f"较 MA{ma_window} {_signed(ma_dev)}")
        if amount_wan is not None:
            reasons.append(f"当日成交 {amount_wan / 10000.0:.2f} 亿" if amount_wan >= 10000
                           else f"当日成交 {amount_wan:.0f} 万")
        if c.signal_count > 0:
            reasons.append(f"历史同类信号 {c.signal_count} 次，胜率 {c.win_rate_pct:.0f}%")
        if sealed_up:
            reasons.append("今日涨停封板")

        items.append(WatchItem(
            ts_code=code,
            name=name,
            industry=industries.get(code, ""),
            close=close,
            pct_chg=pct,
            amount_wan=amount_wan,
            drawdown_pct=drawdown,
            gain_pct=round(gain, 2) if gain is not None else None,
            ma_value=ma_value,
            ma_dev_pct=ma_dev,
            support=support,
            resistance=resistance,
            stop_price=round(close * (1 - params.risk.stop_loss_pct / 100.0), 2),
            take_price=round(close * (1 + params.risk.take_profit_pct / 100.0), 2),
            sealed_up=sealed_up,
            signal_count=c.signal_count,
            win_rate_pct=round(c.win_rate_pct, 1),
            win_rate_ci_low_pct=round(c.win_rate_ci_low_pct, 1),
            win_rate_ci_high_pct=round(c.win_rate_ci_high_pct, 1),
            expectancy_pct=round(c.expectancy_pct, 2),
            avg_return_pct=round(c.avg_return_pct, 2),
            profit_factor=round(pf, 2) if pf is not None else None,
            avg_hold_days=round(c.avg_hold_days, 1),
            sample_warning=c.sample_warning,
            grade=grade,
            grade_text=GRADE_TEXT[grade],
            grade_reason=grade_reason,
            reasons=reasons,
        ))

    # 排序：重点 > 关注 > 观察；同级样本充足优先、历史胜率高的在前、样本多的在前
    items.sort(key=lambda x: (
        _GRADE_ORDER.get(x.grade, 9),
        x.sample_warning,
        -x.win_rate_pct,
        -x.signal_count,
        x.ts_code,
    ))
    focus_n = sum(1 for x in items if x.grade == GRADE_FOCUS)
    watch_n = sum(1 for x in items if x.grade == GRADE_WATCH)
    observe_n = sum(1 for x in items if x.grade == GRADE_OBSERVE)
    counts = {
        "total": len(items),
        "focus": focus_n,
        "watch": watch_n,
        "observe": observe_n,
        "solid": sum(1 for x in items if not x.sample_warning),
        "pool": focus_n + watch_n,  # 关注池 = 重点 + 关注（观察不纳入）
    }
    note = (
        f"数据截至 {target_day.isoformat()} 收盘，以下名单供下一交易日参考。"
        f"策略初筛通过 {len(items)} 只，按历史同类信号赢面定级后纳入关注池 "
        f"{focus_n + watch_n} 只（重点 {focus_n} / 关注 {watch_n}），其余 {observe_n} 只"
        "赢面未达标归入观察。本地日线不含量比/换手率，策略里「有没有人买」一关未参与否决，"
        "初筛偏宽，请以定级结果为准。参考买入价 = 筛选日收盘价（策略按尾盘信号买入），"
        "止损/止盈按当前风控参数推算；历史胜率只统计目标日之前的同类信号。"
        "非实时行情，不构成投资建议。"
    )
    return WatchlistResult(
        as_of=base.as_of,
        lookback_start=base.lookback_start,
        lookback_end=base.lookback_end,
        min_samples=base.min_samples,
        regime_enabled=regime_enabled,
        regime_ok=regime_ok,
        regime_ma_window=params.universe.regime_ma_window,
        regime_note=regime_note,
        levels=levels,
        items=items,
        counts=counts,
        baseline_win_rate_pct=round(base.baseline_win_rate_pct, 1),
        baseline_count=base.baseline_count,
        baseline_expectancy_pct=round(base.baseline_expectancy_pct, 2),
        note=note,
    )
