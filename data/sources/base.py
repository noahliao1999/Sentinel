"""数据源抽象层。

回测引擎与策略层只依赖本模块定义的接口，不直接依赖 Tushare 或任何具体数据源。
以后换数据源，只需新增一个实现 DataSource 的类，核心逻辑不用改。
"""

from abc import ABC, abstractmethod
from dataclasses import dataclass
from datetime import date


@dataclass(frozen=True)
class DailyBar:
    """一只股票某一天的日线数据。

    字段与 Tushare daily 接口对齐，但不暴露 Tushare 特有概念。
    """

    ts_code: str          # 股票代码，如 000001.SZ
    trade_date: date      # 交易日
    open: float           # 开盘价
    high: float           # 最高价（回测止盈触发用）
    low: float            # 最低价（回测止损触发用）
    close: float          # 收盘价
    pre_close: float      # 昨收价
    change: float         # 涨跌额
    pct_chg: float        # 涨跌幅（%）
    vol: float            # 成交量（手）
    amount: float         # 成交额（千元）


class DataSource(ABC):
    """数据源接口：按日期拉取全市场日线，以及交易日历。"""

    @abstractmethod
    def trading_days(self, start: date, end: date) -> list[date]:
        """返回 [start, end] 区间内的交易日列表（升序）。"""
        raise NotImplementedError

    @abstractmethod
    def daily_by_date(self, day: date) -> list[DailyBar]:
        """返回某个交易日的全市场日线数据。"""
        raise NotImplementedError

    @abstractmethod
    def benchmark_daily(self, code: str, start: date, end: date) -> list[DailyBar]:
        """返回基准指数（如沪深300）的日线，用于大盘对比。"""
        raise NotImplementedError
