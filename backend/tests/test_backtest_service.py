"""回测编排服务单元测试：注入假数据服务，不读真实文件。"""

from datetime import date, timedelta
from unittest.mock import MagicMock

import pandas as pd
import pytest

from backend.app.services.backtest_service import BacktestService


def make_frame():
    rows = []
    start = date(2025, 1, 1)
    for i in range(30):
        d = date.fromordinal(start.toordinal() + i)
        base = 8.0 + i * 0.05
        rows.append({
            "ts_code": "000001.SZ", "trade_date": d,
            "open": base, "high": base + 0.3, "low": base - 0.3, "close": base,
        })
    return pd.DataFrame(rows)


def test_run_produces_full_report():
    fake = MagicMock()
    fake.daily.return_value = make_frame()
    service = BacktestService(data_service=fake)
    report = service.run(date(2025, 1, 1), date(2025, 1, 30))
    assert report.metrics.initial_cash == 1_000_000.0
    assert len(report.equity_curve) == 30
    assert isinstance(report.metrics.total_return_pct, float)


def test_run_raises_when_no_data():
    fake = MagicMock()
    fake.daily.return_value = pd.DataFrame()
    service = BacktestService(data_service=fake)
    with pytest.raises(ValueError, match="没有数据"):
        service.run(date(2025, 1, 1), date(2025, 1, 30))
