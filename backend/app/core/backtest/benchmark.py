"""沪深300 基准对比：计算同期指数收益率，判断是否跑赢大盘。"""

from dataclasses import dataclass

import pandas as pd

from .engine import BacktestResult
from .metrics import total_return


@dataclass
class BenchmarkComparison:
    benchmark_return_pct: float   # 基准同期收益率
    strategy_return_pct: float    # 策略总收益率
    outperformed: bool            # 是否跑赢大盘
    excess_pct: float             # 超额收益（策略 - 基准）


def compare_with_benchmark(result: BacktestResult, benchmark_close: pd.Series) -> BenchmarkComparison:
    """用基准指数收盘价序列计算同期收益率。

    benchmark_close: 与回测同区间的指数收盘价（按日期升序）。
    只用到首个和末个价格，不涉及未来函数。
    """
    strategy_ret = total_return(result)
    if benchmark_close is None or len(benchmark_close) < 2:
        return BenchmarkComparison(0.0, strategy_ret, False, strategy_ret)
    start = float(benchmark_close.iloc[0])
    end = float(benchmark_close.iloc[-1])
    bench_ret = (end - start) / start * 100.0 if start else 0.0
    return BenchmarkComparison(
        benchmark_return_pct=bench_ret,
        strategy_return_pct=strategy_ret,
        outperformed=strategy_ret > bench_ret,
        excess_pct=strategy_ret - bench_ret,
    )


def equal_weight_index(frame: pd.DataFrame) -> pd.Series:
    """全市场等权指数：起点 1.0，按每日全市场涨跌幅等权均值累乘（不含首日）。

    frame 需含 trade_date / pct_chg 列。用于给"小盘题材/全市场选股"一个更公平的
    对照（沪深300 对这类策略天然偏弱）。数据不足返回空 Series。
    """
    if frame is None or frame.empty:
        return pd.Series(dtype=float)
    if "trade_date" not in frame.columns or "pct_chg" not in frame.columns:
        return pd.Series(dtype=float)
    d = frame[["trade_date", "pct_chg"]].copy()
    d["pct_chg"] = pd.to_numeric(d["pct_chg"], errors="coerce")
    daily = d.dropna(subset=["pct_chg"]).groupby("trade_date")["pct_chg"].mean() / 100.0
    daily = daily.sort_index()
    if len(daily) < 2:
        return pd.Series(dtype=float)
    values = [1.0]
    for r in daily.iloc[1:].tolist():
        values.append(values[-1] * (1.0 + r))
    return pd.Series(values, index=daily.index, dtype=float)
