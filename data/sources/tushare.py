"""Tushare 数据源实现。

200 积分档可拉取日线。限频或无权时明确抛错，绝不静默当作空数据返回——
这是需求文档定下的底线：拉不到要明确标注，不能用假数据填充。
"""

from datetime import date, datetime

import tushare as ts

from .base import DailyBar, DataSource

# 基准指数默认：沪深300
DEFAULT_BENCHMARK = "000300.SH"


class TushareSource(DataSource):
    """基于 Tushare Pro 的数据源。"""

    def __init__(self, token: str):
        if not token or not token.strip():
            raise ValueError("Tushare token 不能为空")
        ts.set_token(token.strip())
        self._pro = ts.pro_api()

    @staticmethod
    def _fmt(day: date) -> str:
        """date -> Tushare 的 YYYYMMDD 格式。"""
        return day.strftime("%Y%m%d")

    @staticmethod
    def _parse(raw: str) -> date:
        """Tushare 的 YYYYMMDD -> date。"""
        return datetime.strptime(raw, "%Y%m%d").date()

    def trading_days(self, start: date, end: date) -> list[date]:
        df = self._pro.trade_cal(
            exchange="SSE",
            start_date=self._fmt(start),
            end_date=self._fmt(end),
            is_open="1",
            fields="cal_date",
        )
        if df is None or df.empty:
            raise RuntimeError(f"交易日历拉取为空：{start} ~ {end}，请检查 token 权限或接口限频")
        return sorted(self._parse(d) for d in df["cal_date"])

    def daily_by_date(self, day: date) -> list[DailyBar]:
        df = self._pro.daily(trade_date=self._fmt(day))
        if df is None:
            raise RuntimeError(f"{day} 日线拉取返回空对象，可能是接口限频，请稍后重试")
        # 当天非交易日返回空列表是正常的；此处不抛错，由调用方按交易日历判断
        return [self._to_bar(row) for row in df.to_dict("records")]

    def benchmark_daily(self, code: str, start: date, end: date) -> list[DailyBar]:
        df = self._pro.index_daily(
            ts_code=code or DEFAULT_BENCHMARK,
            start_date=self._fmt(start),
            end_date=self._fmt(end),
        )
        if df is None or df.empty:
            raise RuntimeError(f"基准指数 {code} 拉取为空：{start} ~ {end}")
        result = [self._to_bar(row) for row in df.to_dict("records")]
        return sorted(result, key=lambda b: b.trade_date)

    @staticmethod
    def _to_bar(row: dict) -> DailyBar:
        """把 Tushare 的一行记录映射成 DailyBar；缺失数值按 0 处理。"""
        def num(key: str) -> float:
            value = row.get(key)
            return float(value) if value is not None else 0.0

        return DailyBar(
            ts_code=str(row["ts_code"]),
            trade_date=TushareSource._parse(str(row["trade_date"])),
            open=num("open"),
            high=num("high"),
            low=num("low"),
            close=num("close"),
            pre_close=num("pre_close"),
            change=num("change"),
            pct_chg=num("pct_chg"),
            vol=num("vol"),
            amount=num("amount"),
        )
