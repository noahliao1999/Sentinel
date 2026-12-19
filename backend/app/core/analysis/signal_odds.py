"""信号胜率分析：回答"如果今天按策略出手，这类信号历史上赢面多大"。

和账户级回测的区别（两者互补，不互相替代）：
- 回测是账户级、连续撮合（持仓上限/买入间隔/冷静期/账户止损），回答"这套策略能赚多少"。
- 本模块是信号级、逐笔独立模拟，回答"这一个买入信号本身的历史胜率多高"，
  把结论摆出来，由用户自己决定要不要出手。

口径（务必与策略/回测一致）：
- 买入信号判定复用 screen_batch.passed_set，与选股、回测完全同一套标准。
- 目标日当天通过筛选的票 = 今日候选；目标日之前的同类信号 = 历史样本
  （目标日当天买入的结果尚未可知，不计入样本，避免用未来数据粉饰胜率）。
- 每个历史信号按其"次日之后"的真实走势模拟：同日既触止盈又触止损按止损先，
  最多持有 max_hold_days 个交易日，到期按收盘价卖出——与回测引擎卖出顺序一致。
- 买卖成本复用回测的 CostConfig（佣金/印花税/滑点），用固定名义金额模拟，
  避免最低 5 元佣金对小资金失真。
- 防未来函数：信号判断只用当日及之前数据；卖出模拟只用信号日之后数据。

样本数不足时标记 sample_warning，界面须明确提示"样本太少，仅供参考"。
"""

from dataclasses import dataclass
from datetime import date

import pandas as pd

from ..backtest.adjust import with_adjusted
from ..backtest.costs import CostConfig, buy_cost, sell_cost
from ..market_rules import is_sealed_limit_down, is_sealed_limit_up
from ..strategy.params import StrategyParams
from ..strategy.screen_batch import passed_set

MIN_SAMPLES = 5       # 低于这个数视为样本不足
NOTIONAL = 100_000.0  # 单笔模拟的名义投入金额（元）
RECENT_N = 5          # 展示最近几次出手


@dataclass
class Outcome:
    """历史某一次信号的模拟结果。"""

    signal_day: date
    sell_day: date
    pnl_pct: float
    exit_reason: str
    hold_days: int = 0   # 实际持有交易日数


@dataclass
class CandidateOdds:
    """一只今日候选股的历史信号胜率。"""

    ts_code: str
    signal_count: int
    win_rate_pct: float
    avg_return_pct: float
    avg_win_pct: float
    avg_loss_pct: float
    profit_factor: float | None   # 盈亏比：平均盈利 / 平均亏损绝对值；全胜为 None
    recent: list[Outcome]
    sample_warning: bool
    # 统计严谨性（小样本下点估计会骗人，所以给区间和基准）
    win_rate_ci_low_pct: float = 0.0   # 胜率 95% Wilson 置信区间下界
    win_rate_ci_high_pct: float = 100.0
    expectancy_pct: float = 0.0        # 单笔期望收益率（%）
    avg_hold_days: float = 0.0         # 平均持有交易日数


@dataclass
class SignalOddsResult:
    as_of: date
    lookback_start: date
    lookback_end: date
    min_samples: int
    candidates: list[CandidateOdds]
    # 全市场同类信号基准（用于对照：个股胜率是否只是市场 beta）
    baseline_win_rate_pct: float = 0.0
    baseline_count: int = 0
    baseline_expectancy_pct: float = 0.0


def wilson_interval(wins: int, n: int, z: float = 1.96) -> tuple[float, float]:
    """二项比例的 Wilson 95% 置信区间（%）。小样本比正态近似更可靠。"""
    if n <= 0:
        return 0.0, 100.0
    p = wins / n
    denom = 1.0 + z * z / n
    center = (p + z * z / (2 * n)) / denom
    margin = z * ((p * (1 - p) / n + z * z / (4 * n * n)) ** 0.5) / denom
    return max(0.0, (center - margin) * 100.0), min(100.0, (center + margin) * 100.0)


def analyze(data: pd.DataFrame, target_day: date,
            params: StrategyParams | None = None,
            costs: CostConfig | None = None,
            names: dict[str, str] | None = None) -> SignalOddsResult:
    """计算目标日候选股的历史信号胜率。

    data: 全市场日线（ts_code, trade_date, open, high, low, close），截至 target_day。
    target_day: 用户想出手的那一天；当天通过的票作为候选。
    """
    params = params or StrategyParams()
    costs = costs or CostConfig()
    names = names or {}
    risk = params.risk

    if data.empty:
        return SignalOddsResult(target_day, target_day, target_day, MIN_SAMPLES, [])

    # 复权价模拟：避免除权跳空误触止损；收益率口径不受价格缩放影响
    d = with_adjusted(data)
    d["trade_date"] = pd.to_datetime(d["trade_date"]).dt.date

    # 同一套信号口径：一次算出所有 (code, day) 是否通过筛选
    passed = passed_set(d, params, names=names)

    # 一次遍历把信号按股票归类：目标日=候选，之前=历史样本。
    # 避免"对每只候选股扫描整个 passed 集合"的 O(N²) 瓶颈。
    candidates: set[str] = set()
    signals_by_code: dict[str, list[date]] = {}
    for code, day in passed:
        if day == target_day:
            candidates.add(code)
        elif day < target_day:
            signals_by_code.setdefault(code, []).append(day)
    if not candidates:
        return SignalOddsResult(
            target_day, d["trade_date"].min(), d["trade_date"].max(), MIN_SAMPLES, [],
        )

    # 全市场基准需要所有有历史信号的票；候选股也参与基准（同类信号一视同仁）
    need = set(signals_by_code) | candidates
    result: list[CandidateOdds] = []
    baseline_outcomes: list[Outcome] = []
    sub = d[d["ts_code"].isin(need)]
    for code, g in sub.groupby("ts_code"):
        g = g.sort_values("trade_date", kind="mergesort")
        days = g["trade_date"].tolist()
        pos = {day: i for i, day in enumerate(days)}
        open_ = g["adj_open"].to_numpy(dtype=float)
        high = g["adj_high"].to_numpy(dtype=float)
        low = g["adj_low"].to_numpy(dtype=float)
        close = g["adj_close"].to_numpy(dtype=float)
        # 封板判定必须用原始涨跌幅（复权会改变涨跌幅数值）
        pct = (g["pct_chg"].to_numpy(dtype=float)
               if "pct_chg" in g.columns else None)
        code_name = names.get(code, "")
        outcomes: list[Outcome] = []
        for sig_day in sorted(signals_by_code.get(code, [])):
            i = pos.get(sig_day)
            if i is None:
                continue
            outcome = _simulate_one(
                i, days, open_, high, low, close, risk, costs,
                exit_on_support=params.price.exit_on_support_break,
                support_window=params.price.support_window,
                pct=pct, ts_code=code, name=code_name,
            )
            if outcome is not None:  # 数据不足以完成平仓的样本跳过
                outcomes.append(outcome)
        baseline_outcomes.extend(outcomes)  # 基准=所有历史同类信号（含非候选股）
        if code in candidates:
            result.append(_summarize(code, outcomes))

    baseline = _summarize("__baseline__", baseline_outcomes)
    # 排序：样本充足优先，再看胜率、样本数，避免 1 战 1 胜虚高排前面误导
    result.sort(key=lambda c: (not c.sample_warning, c.win_rate_pct, c.signal_count),
                reverse=True)
    return SignalOddsResult(
        as_of=target_day,
        lookback_start=d["trade_date"].min(),
        lookback_end=d["trade_date"].max(),
        min_samples=MIN_SAMPLES,
        candidates=result,
        baseline_win_rate_pct=baseline.win_rate_pct,
        baseline_count=baseline.signal_count,
        baseline_expectancy_pct=baseline.expectancy_pct,
    )


def _simulate_one(i: int, days: list, open_, high, low, close, risk,
                  costs: CostConfig, exit_on_support: bool = False,
                  support_window: int = 20, pct=None, ts_code: str = "",
                  name: str = "") -> Outcome | None:
    """模拟单个历史信号：i 为信号日在数组中的位置，之后逐日按止盈/止损/到期卖出。

    - 信号日涨停封板 → 按收盘价买不到，该信号不成立（返回 None，不计样本）；
    - 持有期跌停封死 → 当日卖不掉，顺延到下一交易日；
    - 返回 None 表示后续数据不足以完成这笔交易（不计入样本）。
    """
    sig_day = days[i]
    if pct is not None and is_sealed_limit_up(pct[i], high[i], close[i], ts_code, name):
        return None
    buy_exec = float(close[i]) * (1 + costs.slippage_pct / 100.0)
    if buy_exec <= 0:
        return None

    stop = buy_exec * (1 - risk.stop_loss_pct / 100.0)
    take = buy_exec * (1 + risk.take_profit_pct / 100.0)
    peak = buy_exec

    # 用固定名义金额算费用，与引擎 _open_position / _close_position 同口径
    shares = int(NOTIONAL // (buy_exec * 100)) * 100
    if shares <= 0:
        return None
    buy_amount = buy_exec * shares
    buy_fee = buy_cost(buy_amount, costs).total

    n = len(days)
    max_hold = risk.max_hold_days
    for j in range(i + 1, n):
        hold_days = j - i
        # 移动止损：用截至昨日的最高价上移止损线（与引擎一致）
        if risk.trailing_stop_pct > 0:
            trail = peak * (1 - risk.trailing_stop_pct / 100.0)
            if trail > stop:
                stop = trail
        # 跌停封死卖不掉：顺延到下一交易日再判断（与引擎一致）
        if pct is not None and is_sealed_limit_down(pct[j], low[j], close[j], ts_code, name):
            peak = max(peak, float(high[j]))
            continue
        # 同日双触发按止损先（与引擎一致）；跳空低开按开盘价成交
        if low[j] <= stop:
            trigger = min(stop, float(open_[j])) if open_[j] > 0 else stop
            return _finish(sig_day, days[j], trigger, shares, buy_amount, buy_fee, "止损", costs, hold_days)
        # 跌破支撑位离场：支撑位 = 前 N 日最低价（不含当日，与引擎一致）
        if exit_on_support and j >= support_window:
            support = float(low[j - support_window:j].min())
            if support > 0 and low[j] <= support:
                trigger = min(support, float(open_[j])) if open_[j] > 0 else support
                return _finish(sig_day, days[j], trigger, shares, buy_amount, buy_fee,
                               "支撑止损", costs, hold_days)
        if high[j] >= take:
            return _finish(sig_day, days[j], take, shares, buy_amount, buy_fee, "止盈", costs, hold_days)
        if hold_days >= max_hold:
            return _finish(sig_day, days[j], float(close[j]), shares,
                           buy_amount, buy_fee, "到期", costs, hold_days)
        peak = max(peak, float(high[j]))
    return None  # 数据用完仍未平仓：样本不完整，排除


def _finish(sig_day, sell_day, trigger_price, shares, buy_amount, buy_fee,
            reason, costs: CostConfig, hold_days: int = 0) -> Outcome:
    sell_exec = trigger_price * (1 - costs.slippage_pct / 100.0)
    sell_amount = sell_exec * shares
    sell_fee = sell_cost(sell_amount, costs).total
    pnl = sell_amount - sell_fee - buy_amount - buy_fee
    pnl_pct = pnl / (buy_amount + buy_fee) * 100.0 if buy_amount else 0.0
    return Outcome(sig_day, sell_day, pnl_pct, reason, hold_days)


def _summarize(code: str, outcomes: list[Outcome]) -> CandidateOdds:
    n = len(outcomes)
    if n == 0:
        return CandidateOdds(code, 0, 0.0, 0.0, 0.0, 0.0, None, [], True)

    wins = [o.pnl_pct for o in outcomes if o.pnl_pct > 0]
    losses = [o.pnl_pct for o in outcomes if o.pnl_pct <= 0]
    avg_win = sum(wins) / len(wins) if wins else 0.0
    avg_loss = sum(losses) / len(losses) if losses else 0.0
    profit_factor = (avg_win / abs(avg_loss)) if losses and avg_loss != 0 else None
    ci_low, ci_high = wilson_interval(len(wins), n)
    return CandidateOdds(
        ts_code=code,
        signal_count=n,
        win_rate_pct=len(wins) / n * 100.0,
        avg_return_pct=sum(o.pnl_pct for o in outcomes) / n,
        avg_win_pct=avg_win,
        avg_loss_pct=avg_loss,
        profit_factor=profit_factor,
        recent=sorted(outcomes, key=lambda o: o.signal_day)[-RECENT_N:],
        sample_warning=n < MIN_SAMPLES,
        win_rate_ci_low_pct=ci_low,
        win_rate_ci_high_pct=ci_high,
        expectancy_pct=sum(o.pnl_pct for o in outcomes) / n,
        avg_hold_days=sum(o.hold_days for o in outcomes) / n,
    )
