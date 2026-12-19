"""回测指标计算：总收益率、胜率、最大回撤、收益曲线。纯函数，无副作用。"""

from .engine import BacktestResult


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
