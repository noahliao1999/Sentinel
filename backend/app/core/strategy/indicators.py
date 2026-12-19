"""指标计算：全部基于日线收盘/最高/最低价，不引入任何技术指标库。

防未来函数：所有计算只用到"截至当天"的数据，绝不引用之后的信息。
"""

import pandas as pd


def ma(close: pd.Series, window: int) -> pd.Series:
    """简单移动平均线。"""
    return close.rolling(window=window, min_periods=window).mean()


def deviation_pct(close: float, ma_value: float) -> float:
    """股价偏离均线的百分比（正数表示在均线之上）。"""
    if ma_value == 0:
        return 0.0
    return (close - ma_value) / ma_value * 100.0


def drawdown_from_high(highs: pd.Series) -> float:
    """距区间最高价的回撤百分比（正数，越大表示离高点越远）。"""
    if highs.empty:
        return 0.0
    peak = float(highs.max())
    last = float(highs.iloc[-1])
    if peak == 0:
        return 0.0
    return (peak - last) / peak * 100.0


def recent_gain_pct(close: pd.Series, window: int) -> float:
    """近 window 个交易日的涨幅百分比。"""
    if len(close) < window:
        return 0.0
    start = float(close.iloc[-window])
    end = float(close.iloc[-1])
    if start == 0:
        return 0.0
    return (end - start) / start * 100.0


def support_low(lows: pd.Series, window: int) -> float:
    """支撑位：近 window 日最低价。"""
    if lows.empty:
        return 0.0
    return float(lows.tail(window).min())


def resistance_high(highs: pd.Series, window: int) -> float:
    """压力位：近 window 日最高价。"""
    if highs.empty:
        return 0.0
    return float(highs.tail(window).max())
