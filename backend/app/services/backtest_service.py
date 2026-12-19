"""回测编排服务：串起数据服务、策略参数、引擎、指标与基准对比。

核心引擎不读文件——数据由 data 层经 DataService 提供；本层负责编排。
"""

from datetime import date

from data.service import DataService

from ..core.backtest.benchmark import compare_with_benchmark, equal_weight_index
from ..core.backtest.costs import CostConfig
from ..core.backtest.engine import BacktestEngine
from ..core.backtest import metrics
from ..core.strategy.params import StrategyParams
from ..core.strategy.screen_batch import passed_set
from ..schemas.backtest import (
    BacktestMetrics, BacktestReport, BenchmarkItem, EquityPoint,
    MonthlyReturnItem, SensitivityItem, SensitivityResult, TradeItem,
)

DEFAULT_SENSITIVITY_SLIPPAGES = (0.0, 0.05, 0.1, 0.2, 0.3, 0.5)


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
            on_log(
                "提示：ST 过滤按当前名称快照识别（本地只存最新股票名称，无历史名称变更），"
                "历史 ST 可能漏判；回测未计分红税与停牌复牌差异，结果仅供研究"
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
        pf = metrics.profit_factor(result)
        payoff = metrics.payoff_ratio(result)
        report_metrics = BacktestMetrics(
            total_return_pct=round(metrics.total_return(result), 2),
            win_rate_pct=round(metrics.win_rate(result), 2),
            max_drawdown_pct=round(metrics.max_drawdown(result), 2),
            trade_count=metrics.trade_count(result),
            initial_cash=result.initial_cash,
            final_equity=result.final_equity,
            annualized_return_pct=round(metrics.annualized_return(result), 2),
            annualized_volatility_pct=round(metrics.annualized_volatility(result), 2),
            sharpe_ratio=round(metrics.sharpe_ratio(result), 2),
            calmar_ratio=round(metrics.calmar_ratio(result), 2),
            max_drawdown_days=metrics.max_drawdown_days(result),
            profit_factor=round(pf, 2) if pf is not None else None,
            payoff_ratio=round(payoff, 2) if payoff is not None else None,
            avg_win_pct=round(metrics.avg_win_pct(result), 2),
            avg_loss_pct=round(metrics.avg_loss_pct(result), 2),
            expectancy_pct=round(metrics.expectancy_pct(result), 2),
            avg_hold_days=round(metrics.avg_hold_days(result), 1),
            max_consecutive_losses=metrics.max_consecutive_losses(result),
        )

        # 4. 收益曲线与交易明细
        curve = [EquityPoint(day=p.day, equity=p.equity) for p in result.equity_curve]
        trades = [
            TradeItem(
                ts_code=t.ts_code, buy_date=t.buy_date, sell_date=t.sell_date,
                buy_price=t.buy_price, sell_price=t.sell_price, shares=t.shares,
                pnl=t.pnl, pnl_pct=t.pnl_pct, exit_reason=t.exit_reason,
                hold_days=getattr(t, "hold_days", 0),
            )
            for t in result.trades
        ]

        # 5. 基准对比（有数据才做，没有就留空，不用假数据）
        benchmark = self._benchmark(start, end, result)
        equal_weight = self._equal_weight(frame, result)

        # 6. 月度收益（按月权益变化，首月基准为初始资金）
        monthly = [
            MonthlyReturnItem(month=month, return_pct=round(ret, 2),
                              equity=round(equity, 2))
            for month, ret, equity in metrics.monthly_returns(result)
        ]

        return BacktestReport(metrics=report_metrics, equity_curve=curve,
                              trades=trades, benchmark=benchmark,
                              equal_weight=equal_weight,
                              monthly_returns=monthly)

    def sensitivity(self, start: date, end: date,
                    params: StrategyParams | None = None,
                    slippages: list[float] | None = None) -> SensitivityResult:
        """滑点敏感性：同一份数据与筛选结果，仅改变滑点重跑撮合。

        选股信号本身不随滑点变化，所以 passed 只算一次，各情景复用；
        佣金、印花税、过户费与其他参数保持不变，用来回答
        「如果实际成交比收盘价差这么多，收益还剩多少」。
        """
        params = params or StrategyParams()
        scenarios = (DEFAULT_SENSITIVITY_SLIPPAGES
                     if slippages is None else tuple(slippages))
        frame = self._data.daily(start, end)
        if frame.empty:
            raise ValueError("所选区间没有数据，请先用 pull 命令拉取日线")
        names = self._names()
        passed = passed_set(frame, params, names=names)
        items: list[SensitivityItem] = []
        for slip in scenarios:
            costs = CostConfig(slippage_pct=float(slip))
            engine = BacktestEngine(params=params, costs=costs)
            result = engine.run(frame, passed=passed, names=names)
            items.append(SensitivityItem(
                slippage_pct=round(float(slip), 2),
                total_return_pct=round(metrics.total_return(result), 2),
                annualized_return_pct=round(metrics.annualized_return(result), 2),
                max_drawdown_pct=round(metrics.max_drawdown(result), 2),
                trade_count=metrics.trade_count(result),
                win_rate_pct=round(metrics.win_rate(result), 2),
                sharpe_ratio=round(metrics.sharpe_ratio(result), 2),
            ))
        return SensitivityResult(
            scenarios=items,
            base_slippage_pct=CostConfig().slippage_pct,
            note="同一份本地日线与筛选结果，仅改变滑点（买卖各一次）重跑撮合；"
                 "佣金/印花税/过户费与其他参数不变，非实时行情。",
        )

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

    def _equal_weight(self, frame, result) -> BenchmarkItem | None:
        """全市场等权基准：用回测同一份日线自算，不依赖指数行情。"""
        try:
            series = equal_weight_index(frame)
        except Exception:
            return None
        if len(series) < 2:
            return None
        cmp = compare_with_benchmark(result, series)
        return BenchmarkItem(
            benchmark_return_pct=round(cmp.benchmark_return_pct, 2),
            strategy_return_pct=round(cmp.strategy_return_pct, 2),
            outperformed=cmp.outperformed,
            excess_pct=round(cmp.excess_pct, 2),
        )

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
