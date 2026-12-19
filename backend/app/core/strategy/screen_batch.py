"""批量选股筛选：向量化算出全市场每天的通过情况，供回测引擎 O(1) 查询。

与 filters.screen（单票诊断用）是同一套判断口径，但用 pandas 向量化实现，
避免回测时对 5500 只票 × 267 天逐次做 rolling（那是 O(天数²) 的主要瓶颈）。

一致性由测试锁定：batch 的通过集合须与逐票 screen 的结果完全一致。
"""

from datetime import date

import pandas as pd

from ..backtest.adjust import with_adjusted
from .params import StrategyParams
from .universe import eligible_mask


def passed_set(data: pd.DataFrame, params: StrategyParams | None = None,
               names: dict[str, str] | None = None) -> set[tuple[str, date]]:
    """返回所有通过筛选的 (股票代码, 交易日) 集合。

    数据不可得的量比/换手率按"未验证、不否决"处理，与 filters.screen 一致。
    指标一律用复权价（with_adjusted）计算，避免除权跳空制造假信号。
    """
    params = params or StrategyParams()
    result: set[tuple[str, date]] = set()
    if data.empty:
        return result

    d = with_adjusted(data)
    d["trade_date"] = pd.to_datetime(d["trade_date"]).dt.date

    for code, g in d.groupby("ts_code", sort=False):
        g = g.sort_values("trade_date", kind="mergesort")
        close = g["adj_close"].astype(float)
        high = g["adj_high"].astype(float)

        # 均线窗口由参数决定，窗口不足不通过（与 screen 的 min_periods 一致）
        ma_window = params.trend.ma_window
        ma20 = close.rolling(ma_window, min_periods=ma_window).mean()
        # 距高点回撤：观察窗口内最高价 vs 当日最高价（窗口 0 表示全部历史）
        dd_window = params.position.drawdown_window
        peak = high.rolling(dd_window, min_periods=1).max() if dd_window > 0 else high.cummax()
        drawdown = (peak - high) / peak.where(peak != 0) * 100
        # 近 N 日涨幅：相对 N-1 个交易日前的收盘价（与 recent_gain_pct 一致）
        gain_window = params.position.gain_window
        prev = close.shift(gain_window - 1)
        gain = (close - prev) / prev.where(prev != 0) * 100

        if params.trend.long_term_up:
            above = (close > ma20) if params.trend.above_ma else pd.Series(True, index=g.index)
            deviation = (close - ma20) / ma20.where(ma20 != 0) * 100
            trend_ok = ma20.notna() & above & (deviation <= params.trend.max_deviation_pct)
        else:
            trend_ok = pd.Series(True, index=g.index)

        position_ok = (
            (drawdown >= params.position.min_drawdown_pct)
            & (gain <= params.position.max_recent_gain_pct)
        )
        mask = trend_ok.fillna(False) & position_ok.fillna(False)

        # 股票池过滤：ST / 次新 / 成交额过低 先剔除（与 filters.screen 同口径）
        mask = mask & eligible_mask(g, params.universe, names=names, code=code)

        for day in g.loc[mask, "trade_date"]:
            result.add((code, day))

    return result
