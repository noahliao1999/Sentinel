"""市场状态过滤（择时开关）：全市场等权指数与均线相对位置。

纯函数，输入带 trade_date / pct_chg 的行情，输出每个交易日的市场状态：
- 等权指数 = 每日全市场涨跌幅等权均值累乘（起点 1.0）；
- 指数在 MA(ma_window) 上方 → True（允许开新仓），否则 False；
- 数据缺涨跌幅返回空 dict（引擎视为不启用，不静默拦单）；
- 历史不足 ma_window 天时该日 False（未确认不走强，保守）。
"""

from __future__ import annotations

from datetime import date

import pandas as pd


def regime_map(data: pd.DataFrame, ma_window: int = 20) -> dict[date, bool]:
    if data is None or data.empty:
        return {}
    if "trade_date" not in data.columns or "pct_chg" not in data.columns:
        return {}
    d = data[["trade_date", "pct_chg"]].copy()
    d["trade_date"] = pd.to_datetime(d["trade_date"]).dt.date
    d["pct_chg"] = pd.to_numeric(d["pct_chg"], errors="coerce")
    daily = d.dropna(subset=["pct_chg"]).groupby("trade_date")["pct_chg"].mean().sort_index()
    if daily.empty:
        return {}
    idx = (1.0 + daily / 100.0).cumprod()
    ma = idx.rolling(ma_window, min_periods=ma_window).mean()
    out: dict[date, bool] = {}
    for day, m in ma.items():
        if m != m:  # NaN：均线历史不足
            out[day] = False
        else:
            out[day] = bool(idx.loc[day] > m)
    return out
