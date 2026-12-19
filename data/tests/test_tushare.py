"""Tushare 数据源单元测试：只测纯逻辑，不打真实网络请求。"""

from datetime import date

from data.sources.tushare import TushareSource


def test_fmt_and_parse():
    assert TushareSource._fmt(date(2026, 12, 19)) == "20261219"
    assert TushareSource._parse("20261219") == date(2026, 12, 19)


def test_to_bar_maps_fields():
    row = {
        "ts_code": "000001.SZ",
        "trade_date": "20261219",
        "open": 10.1,
        "high": 10.8,
        "low": 9.9,
        "close": 10.5,
        "pre_close": 10.0,
        "change": 0.5,
        "pct_chg": 5.0,
        "vol": 1000.0,
        "amount": 10000.0,
    }
    bar = TushareSource._to_bar(row)
    assert bar.ts_code == "000001.SZ"
    assert bar.trade_date == date(2026, 12, 19)
    assert bar.high == 10.8
    assert bar.low == 9.9
    assert bar.close == 10.5


def test_to_bar_handles_none_as_zero():
    row = {
        "ts_code": "000001.SZ",
        "trade_date": "20261219",
        "open": None,
        "high": None,
        "low": None,
        "close": None,
        "pre_close": None,
        "change": None,
        "pct_chg": None,
        "vol": None,
        "amount": None,
    }
    bar = TushareSource._to_bar(row)
    assert bar.open == 0.0
    assert bar.high == 0.0


def test_empty_token_rejected():
    import pytest
    with pytest.raises(ValueError):
        TushareSource("   ")
