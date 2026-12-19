"""复权处理：用涨跌幅重建后复权价格，消除除权除息造成的价格跳空。

为什么必须做：
- Tushare daily 的 OHLC 是未复权价，但 pct_chg 已按除权后的前收盘计算。
- 送转/分红除权日价格会自然下跳，拿未复权价算均线、回撤、止盈止损会把
  除权跳空误判为"大跌/深回撤"，产生假信号和假止损。

做法（不需要额外数据）：
- 每只票按交易日升序：adj_close_t = adj_close_{t-1} * (1 + pct_chg_t/100)，
  首个交易日 anchor 到其原始收盘价；
- 复权因子 factor_t = adj_close_t / close_t，当日 OHLC 同乘 factor_t，
  保留当日内的相对比例（最高最低开盘都连续）。
- 缺失 pct_chg（合成测试数据/无涨跌幅列）时退回原始价格，保持兼容。

口径提示：这是"总收益再投资"式的后复权序列（视同分红再买入），
不使用分红现金，属略保守的近似；涨跌幅方向、回撤与均线偏离均连续一致。
"""

from __future__ import annotations

import pandas as pd

_OHLC = ("open", "high", "low", "close")


def with_adjusted(data: pd.DataFrame) -> pd.DataFrame:
    """返回带 adj_open/adj_high/adj_low/adj_close/adj_factor 列的副本。

    已带复权列且带 pct_chg 的输入会直接返回副本（幂等，不重复计算）。
    """
    out = data.copy()
    if out.empty:
        for col in _OHLC:
            if col in out.columns:
                out[f"adj_{col}"] = out[col]
                if col == "close":
                    out["adj_factor"] = 1.0
        return out

    if "adj_close" in out.columns and "pct_chg" in out.columns:
        return out

    cols_ok = all(c in out.columns for c in ("ts_code", "trade_date", "close"))
    pct_ok = "pct_chg" in out.columns and pd.to_numeric(
        out["pct_chg"], errors="coerce").notna().any()
    if not (cols_ok and pct_ok):
        # 无复权所需字段：原始价直接当复权价（合成数据/兼容旧测试）
        for col in _OHLC:
            if col in out.columns:
                out[f"adj_{col}"] = pd.to_numeric(out[col], errors="coerce").astype(float)
        if "close" in out.columns:
            out["adj_factor"] = 1.0
        return out

    out = out.reset_index(drop=True)
    work = out[["ts_code", "trade_date", "close"]].copy()
    work["_r"] = 1.0 + pd.to_numeric(out["pct_chg"], errors="coerce").fillna(0.0) / 100.0
    # 极端异常涨跌幅（数据脏值）按 1 处理，避免把复权序列乘爆
    work.loc[(work["_r"] <= 0) | (work["_r"] > 10), "_r"] = 1.0
    work = work.sort_values(["ts_code", "trade_date"], kind="mergesort")

    grouped = work.groupby("ts_code", sort=False)["_r"]
    growth = grouped.cumprod()
    first_r = grouped.transform("first")
    growth = growth / first_r  # 每只票首日 growth=1 -> adj_close=首日收盘
    first_close = work.groupby("ts_code", sort=False)["close"].transform("first").astype(float)
    adj_close = first_close * growth

    close_sorted = work["close"].astype(float)
    factor = adj_close / close_sorted.where(close_sorted != 0)

    adj_sorted = pd.DataFrame({
        "_idx": work.index,
        "adj_close": adj_close.to_numpy(),
        "adj_factor": factor.to_numpy(),
    }).set_index("_idx").sort_index()
    out["adj_close"] = adj_sorted["adj_close"].to_numpy(dtype=float)
    out["adj_factor"] = adj_sorted["adj_factor"].to_numpy(dtype=float)
    for col in ("open", "high", "low"):
        if col in out.columns:
            out[f"adj_{col}"] = (
                pd.to_numeric(out[col], errors="coerce").astype(float)
                * out["adj_factor"]
            )
        else:
            out[f"adj_{col}"] = out["adj_close"]
    return out
