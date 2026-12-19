"""回测结果 API 数据结构：只含纯数据，H5 与 Flutter 共用。"""

from datetime import date

from pydantic import BaseModel


class EquityPoint(BaseModel):
    day: date
    equity: float


class TradeItem(BaseModel):
    ts_code: str
    buy_date: date
    sell_date: date
    buy_price: float
    sell_price: float
    shares: int
    pnl: float
    pnl_pct: float
    exit_reason: str


class BacktestMetrics(BaseModel):
    total_return_pct: float
    win_rate_pct: float
    max_drawdown_pct: float
    trade_count: int
    initial_cash: float
    final_equity: float


class BenchmarkItem(BaseModel):
    benchmark_return_pct: float
    strategy_return_pct: float
    outperformed: bool
    excess_pct: float


class BacktestReport(BaseModel):
    """完整回测报告：界面一次拿到所有展示所需数据。"""

    metrics: BacktestMetrics
    equity_curve: list[EquityPoint]
    trades: list[TradeItem]
    benchmark: BenchmarkItem | None = None
