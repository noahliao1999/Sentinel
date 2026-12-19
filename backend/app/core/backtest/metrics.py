"""回测指标计算：收益、风险、交易质量。纯函数，无副作用。

所有指标只依赖 BacktestResult（权益曲线 + 成交明细），口径：
- 年化按每年 242 个交易日折算；
- 夏普 = 日收益均值 / 日收益标准差 * sqrt(242)，无风险利率默认 0；
- 卡玛 = 年化收益率 / 最大回撤；
- 盈亏比 = 平均盈利% / 平均亏损%绝对值；
- 利润因子 = 总盈利金额 / 总亏损金额绝对值；
- 回撤持续天数 = 从权益高点到收复前高（或区间结束）所用交易日数。
"""

from .engine import BacktestResult

TRADING_DAYS_PER_YEAR = 242


def total_return(result: BacktestResult) -> float:
    """总收益率（%）。"""
    if result.initial_cash <= 0:
        return 0.0
    return (result.final_equity - result.initial_cash) / result.initial_cash * 100.0


def win_rate(result: BacktestResult) -> float:
    """胜率（%）：盈利交易占比。"""
    if not result.trades:
        return 0.0
    wins = sum(1 for t in result.trades if t.pnl > 0)
    return wins / len(result.trades) * 100.0


def max_drawdown(result: BacktestResult) -> float:
    """最大回撤（%）：权益从历史高点到低点的最大跌幅。"""
    peak = 0.0
    worst = 0.0
    for point in result.equity_curve:
        peak = max(peak, point.equity)
        if peak > 0:
            dd = (peak - point.equity) / peak * 100.0
            worst = max(worst, dd)
    return worst


def equity_values(result: BacktestResult) -> list[float]:
    """收益曲线数值序列（供前端画图）。"""
    return [p.equity for p in result.equity_curve]


def trade_count(result: BacktestResult) -> int:
    return len(result.trades)


def _daily_returns(result: BacktestResult) -> list[float]:
    """权益曲线日收益率序列（相邻点比值）。"""
    values = [p.equity for p in result.equity_curve]
    out: list[float] = []
    for i in range(1, len(values)):
        prev = values[i - 1]
        if prev and prev > 0:
            out.append(values[i] / prev - 1.0)
    return out


def _mean_std(xs: list[float]) -> tuple[float, float]:
    n = len(xs)
    if n == 0:
        return 0.0, 0.0
    mean = sum(xs) / n
    if n < 2:
        return mean, 0.0
    var = sum((x - mean) ** 2 for x in xs) / (n - 1)
    return mean, var ** 0.5


def annualized_return(result: BacktestResult) -> float:
    """年化收益率（%）：按 242 交易日/年折算。"""
    n = len(result.equity_curve)
    if n < 1 or result.initial_cash <= 0:
        return 0.0
    years = n / TRADING_DAYS_PER_YEAR
    if years <= 0:
        return 0.0
    if result.final_equity <= 0:
        return -100.0
    ratio = result.final_equity / result.initial_cash
    return (ratio ** (1.0 / years) - 1.0) * 100.0


def annualized_volatility(result: BacktestResult) -> float:
    """年化波动率（%）：日收益标准差 * sqrt(242)。"""
    _, std = _mean_std(_daily_returns(result))
    return std * (TRADING_DAYS_PER_YEAR ** 0.5) * 100.0


def sharpe_ratio(result: BacktestResult, risk_free_rate: float = 0.0) -> float:
    """夏普比率（无风险利率按年化，默认 0）。日收益不足 2 个返回 0。"""
    rets = _daily_returns(result)
    mean, std = _mean_std(rets)
    if std <= 0:
        return 0.0
    excess_daily = mean - risk_free_rate / TRADING_DAYS_PER_YEAR
    return excess_daily / std * (TRADING_DAYS_PER_YEAR ** 0.5)


def calmar_ratio(result: BacktestResult) -> float:
    """卡玛比率 = 年化收益率 / 最大回撤；无回撤返回 0。"""
    mdd = max_drawdown(result)
    if mdd <= 0:
        return 0.0
    return annualized_return(result) / mdd


def max_drawdown_days(result: BacktestResult) -> int:
    """最长回撤持续交易日数：从高点到收复前高（未收复则算到区间结束）的天数。"""
    peak = 0.0
    peak_idx = 0
    worst = 0
    in_drawdown = False
    n = len(result.equity_curve)
    for i, point in enumerate(result.equity_curve):
        if point.equity >= peak:
            if in_drawdown:
                worst = max(worst, i - peak_idx)  # 收复日 - 高点日
                in_drawdown = False
            peak = point.equity
            peak_idx = i
        else:
            in_drawdown = True
    if in_drawdown:
        worst = max(worst, n - 1 - peak_idx)  # 直到区间结束
    return worst


def profit_factor(result: BacktestResult) -> float | None:
    """利润因子 = 总盈利 / 总亏损绝对值；没有亏损单返回 None（不可比）。"""
    gross_win = sum(t.pnl for t in result.trades if t.pnl > 0)
    gross_loss = -sum(t.pnl for t in result.trades if t.pnl < 0)
    if gross_loss <= 0:
        return None
    return gross_win / gross_loss


def avg_win_pct(result: BacktestResult) -> float:
    wins = [t.pnl_pct for t in result.trades if t.pnl > 0]
    return sum(wins) / len(wins) if wins else 0.0


def avg_loss_pct(result: BacktestResult) -> float:
    losses = [t.pnl_pct for t in result.trades if t.pnl <= 0]
    return sum(losses) / len(losses) if losses else 0.0


def payoff_ratio(result: BacktestResult) -> float | None:
    """盈亏比 = 平均盈利% / 平均亏损%绝对值；没有亏损单返回 None。"""
    loss = avg_loss_pct(result)
    if loss >= 0:
        return None
    return avg_win_pct(result) / abs(loss)


def expectancy_pct(result: BacktestResult) -> float:
    """单笔期望收益率（%）= 所有交易收益率的均值。"""
    if not result.trades:
        return 0.0
    return sum(t.pnl_pct for t in result.trades) / len(result.trades)


def avg_hold_days(result: BacktestResult) -> float:
    """平均持有交易日数。"""
    if not result.trades:
        return 0.0
    return sum(getattr(t, "hold_days", 0) for t in result.trades) / len(result.trades)


def max_consecutive_losses(result: BacktestResult) -> int:
    """最长连续亏损笔数（pnl<=0 计为亏损，与胜率口径一致）。"""
    best = cur = 0
    for t in result.trades:
        if t.pnl <= 0:
            cur += 1
            best = max(best, cur)
        else:
            cur = 0
    return best


def monthly_returns(result: BacktestResult) -> list[tuple[str, float, float]]:
    """按月聚合权益：返回 [(YYYY-MM, 当月收益率%, 月末权益)]。

    - 首月基准为初始资金，其后各月基准为上月最后一个交易日权益；
    - 当月收益率 = 月末权益 / 上月末权益 - 1；
    - 权益曲线按交易日升序（引擎保证）。
    """
    out: list[tuple[str, float, float]] = []
    if not result.equity_curve:
        return out
    prev_equity = result.initial_cash
    current_month = ""
    month_end_equity = prev_equity
    for point in result.equity_curve:
        month = point.day.strftime("%Y-%m")
        if not current_month:
            current_month = month
        elif month != current_month:
            ret = ((month_end_equity / prev_equity - 1.0) * 100.0
                   if prev_equity > 0 else 0.0)
            out.append((current_month, ret, month_end_equity))
            prev_equity = month_end_equity
            current_month = month
        month_end_equity = point.equity
    ret = ((month_end_equity / prev_equity - 1.0) * 100.0
           if prev_equity > 0 else 0.0)
    out.append((current_month, ret, month_end_equity))
    return out
