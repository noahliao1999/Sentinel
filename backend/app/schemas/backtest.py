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
    hold_days: int = 0


class BacktestMetrics(BaseModel):
    total_return_pct: float
    win_rate_pct: float
    max_drawdown_pct: float
    trade_count: int
    initial_cash: float
    final_equity: float
    # 风险与交易质量指标（新增，默认值兼容旧调用方）
    annualized_return_pct: float = 0.0
    annualized_volatility_pct: float = 0.0
    sharpe_ratio: float = 0.0
    calmar_ratio: float = 0.0
    max_drawdown_days: int = 0
    profit_factor: float | None = None
    payoff_ratio: float | None = None
    avg_win_pct: float = 0.0
    avg_loss_pct: float = 0.0
    expectancy_pct: float = 0.0
    avg_hold_days: float = 0.0
    max_consecutive_losses: int = 0


class BenchmarkItem(BaseModel):
    benchmark_return_pct: float
    strategy_return_pct: float
    outperformed: bool
    excess_pct: float


class MonthlyReturnItem(BaseModel):
    """单月收益：首月基准为初始资金，其后为上月最后一个交易日权益。"""

    month: str          # YYYY-MM
    return_pct: float
    equity: float


class SensitivityItem(BaseModel):
    """单一滑点情景下的回测结果（其余成本与参数不变）。"""

    slippage_pct: float
    total_return_pct: float
    annualized_return_pct: float
    max_drawdown_pct: float
    trade_count: int
    win_rate_pct: float
    sharpe_ratio: float


class SensitivityResult(BaseModel):
    """滑点敏感性：同一份日线与筛选结果，仅改变滑点重跑撮合。"""

    scenarios: list[SensitivityItem]
    base_slippage_pct: float = 0.05
    note: str = ""


class BacktestReport(BaseModel):
    """完整回测报告：界面一次拿到所有展示所需数据。"""

    metrics: BacktestMetrics
    equity_curve: list[EquityPoint]
    trades: list[TradeItem]
    benchmark: BenchmarkItem | None = None
    equal_weight: BenchmarkItem | None = None  # 全市场等权基准（本地日线自算）
    monthly_returns: list[MonthlyReturnItem] = []
