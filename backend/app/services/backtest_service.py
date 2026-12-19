"""回测编排服务：串起数据服务、策略参数、引擎、指标与基准对比。

核心引擎不读文件——数据由 data 层经 DataService 提供；本层负责编排。
"""

from datetime import date

from data.service import DataService

from ..core.backtest.benchmark import compare_with_benchmark
from ..core.backtest.engine import BacktestEngine
from ..core.backtest import metrics
from ..core.strategy.params import StrategyParams
from ..schemas.backtest import (
    BacktestMetrics, BacktestReport, BenchmarkItem, EquityPoint, TradeItem,
)


class BacktestService:
    """一次回测的完整编排。"""

    def __init__(self, data_service: DataService | None = None):
        self._data = data_service or DataService()

    def run(self, start: date, end: date, params: StrategyParams | None = None,
            on_progress=None, on_log=None) -> BacktestReport:
        params = params or StrategyParams()
        if on_log:
            on_log(
                f"策略参数：均线{params.trend.ma_window}日 · "
                f"最小回撤{params.position.min_drawdown_pct:g}% · "
                f"止盈{params.risk.take_profit_pct:g}% / 止损{params.risk.stop_loss_pct:g}% · "
                f"最长持有{params.risk.max_hold_days}天 · "
                f"最多持仓{params.risk.max_open_positions}只"
            )

        # 1. 取数（经数据服务，引擎不直接读文件）
        if on_progress:
            on_progress(0, 0, "正在加载历史数据…")
        frame = self._data.daily(start, end)
        if frame.empty:
            raise ValueError("所选区间没有数据，请先用 pull 命令拉取日线")
        if on_progress:
            on_progress(0, 0, f"已加载 {len(frame)} 条日线，开始筛选与撮合…")

        # 2. 跑引擎（传入股票名称用于 ST 涨跌停阈值识别）
        engine = BacktestEngine(params=params)
        result = engine.run(frame, on_progress=on_progress, on_log=on_log,
                            names=self._names())

        # 3. 指标
        report_metrics = BacktestMetrics(
            total_return_pct=metrics.total_return(result),
            win_rate_pct=metrics.win_rate(result),
            max_drawdown_pct=metrics.max_drawdown(result),
            trade_count=metrics.trade_count(result),
            initial_cash=result.initial_cash,
            final_equity=result.final_equity,
        )

        # 4. 收益曲线与交易明细
        curve = [EquityPoint(day=p.day, equity=p.equity) for p in result.equity_curve]
        trades = [
            TradeItem(
                ts_code=t.ts_code, buy_date=t.buy_date, sell_date=t.sell_date,
                buy_price=t.buy_price, sell_price=t.sell_price, shares=t.shares,
                pnl=t.pnl, pnl_pct=t.pnl_pct, exit_reason=t.exit_reason,
            )
            for t in result.trades
        ]

        # 5. 基准对比（有数据才做，没有就留空，不用假数据）
        benchmark = self._benchmark(start, end, result)

        return BacktestReport(metrics=report_metrics, equity_curve=curve,
                              trades=trades, benchmark=benchmark)

    def _names(self) -> dict[str, str]:
        """取股票名称映射；数据服务不支持或异常时返回空字典。"""
        getter = getattr(self._data, "names", None)
        if not callable(getter):
            return {}
        try:
            value = getter()
        except Exception:
            return {}
        return value if isinstance(value, dict) else {}

    def _benchmark(self, start: date, end: date, result) -> BenchmarkItem | None:
        """从数据服务取沪深300日线做对比；拉不到就返回 None，明确标注无数据。"""
        codes = ["000300.SH", "000300.SS", "399300.SZ"]
        frame = self._data.daily(start, end, codes=codes)
        if frame.empty:
            return None
        close = frame.groupby("trade_date")["close"].last().sort_index()
        if len(close) < 2:
            return None
        cmp = compare_with_benchmark(result, close)
        return BenchmarkItem(
            benchmark_return_pct=cmp.benchmark_return_pct,
            strategy_return_pct=cmp.strategy_return_pct,
            outperformed=cmp.outperformed,
            excess_pct=cmp.excess_pct,
        )
