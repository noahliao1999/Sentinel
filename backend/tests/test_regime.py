"""市场情绪指标与择时过滤测试。"""

from datetime import date, timedelta

import pandas as pd

from backend.app.core.analysis import sentiment
from backend.app.core.backtest.engine import BacktestEngine
from backend.app.core.strategy.params import (
    RiskParams, StrategyParams, UniverseParams,
)
from backend.app.core.strategy.regime import regime_map


def _emotion_frame(days=30):
    """4 只股票 × 30 天；最后一天构造：封板涨停、触板未封、跌停封死、小跌。"""
    start = date(2025, 1, 1)
    rows = []
    for i in range(days):
        d = start + timedelta(days=i)
        last = i == days - 1
        # 指数背景：前几天普涨，保证均线上方
        base_pct = 1.0
        # A：前一天封板，今天继续封板（二连板）
        pct_a = 10.0 if last or i == days - 2 else base_pct
        close_a = 10.0 * (1.0 + (i + 1) * 0.01)
        if last or i == days - 2:
            close_a = 20.0
        rows.append({"ts_code": "A", "trade_date": d, "pct_chg": pct_a,
                     "open": close_a, "high": close_a, "low": close_a, "close": close_a})
        # B：今天触板未封（最高=涨停价 13.2，收盘回落 12）——昨收 12，涨停价 13.2
        pct_b = 10.0 if last else base_pct
        close_b = 12.0
        high_b = 13.2 if last else close_b
        pre_b = 12.0 if last else close_b
        rows.append({"ts_code": "B", "trade_date": d, "pct_chg": pct_b,
                     "pre_close": pre_b, "open": close_b, "high": high_b,
                     "low": close_b, "close": close_b})
        # C：今天跌停封死
        pct_c = -10.0 if last else base_pct
        close_c = 9.0
        rows.append({"ts_code": "C", "trade_date": d, "pct_chg": pct_c,
                     "open": close_c, "high": close_c, "low": close_c, "close": close_c})
        # D：今天小跌
        pct_d = -2.0 if last else base_pct
        rows.append({"ts_code": "D", "trade_date": d, "pct_chg": pct_d,
                     "open": 20.0, "high": 20.1, "low": 19.9, "close": 20.0})
    return pd.DataFrame(rows)


def test_sentiment_counts_and_boards():
    df = _emotion_frame(30)
    day = df["trade_date"].max()
    out = sentiment.compute(df, day, names={}, recent=5, ma_window=10)
    assert out["date"] == day.isoformat()
    assert out["limit_up"] == 2       # A/B 涨停（含触板未封）
    assert out["sealed_up"] == 1      # 只有 A 封住
    assert out["broken"] == 1 and out["broken_rate"] == 50.0
    assert out["limit_down"] == 1 and out["sealed_down"] == 1
    # 昨日封板的 A 今天涨 10% → 溢价 10%
    assert out["premium_pct"] == 10.0
    assert out["max_board"] == 2      # A 二连板
    assert out["board_dist"]["2"] == 1
    # 上涨 A/B，下跌 C/D → 宽度 50%
    assert out["up"] == 2 and out["down"] == 2 and out["breadth_pct"] == 50.0
    assert len(out["recent"]) == 5
    assert out["recent"][-1]["day"] == day.isoformat()
    assert "regime" in out and out["regime"] in ("on", "off")
    assert out["regime_note"]


def test_regime_map_off_when_index_below_ma():
    rows = []
    start = date(2025, 1, 1)
    for i in range(30):
        pct = 1.0 if i < 22 else -2.0
        rows.append({"ts_code": "A", "trade_date": start + timedelta(days=i),
                     "pct_chg": pct})
    m = regime_map(pd.DataFrame(rows), ma_window=10)
    days = sorted(m)
    assert m[days[15]] is True
    assert m[days[-1]] is False
    # 缺涨跌幅列：返回空 dict（不生效，不静默拦单）
    assert regime_map(pd.DataFrame({"trade_date": [start]}), 10) == {}


def _single_stock_regime_frame():
    """单票走势 = 市场走势：前 25 天每天 +1%，之后每天 -2%。"""
    start = date(2025, 1, 1)
    close = 10.0
    rows = []
    for i in range(35):
        if i == 0:
            pct = 0.0
        else:
            pct = 1.0 if i <= 25 else -2.0
            close = close * (1 + pct / 100.0) if i else close
        d = start + timedelta(days=i)
        rows.append({"ts_code": "X", "trade_date": d, "pct_chg": pct,
                     "open": close, "high": close * 1.002, "low": close * 0.998,
                     "close": close})
    return pd.DataFrame(rows)


def test_engine_regime_filter_blocks_buys_in_weak_market():
    df = _single_stock_regime_frame()
    days = sorted(df["trade_date"])
    all_passed = {("X", d) for d in days}
    params = StrategyParams(
        risk=RiskParams(stop_loss_pct=50, take_profit_pct=100, max_hold_days=1,
                        max_open_positions=1, min_days_between_entries=0,
                        cooldown_days_after_loss=0, account_stop_pct=0),
        universe=UniverseParams(exclude_st=False, min_list_days=0, min_amount_wan=0,
                                regime_filter=True, regime_ma_window=10),
    )
    logs: list[str] = []
    result = BacktestEngine(params=params).run(df, passed=all_passed, on_log=logs.append)
    regime = regime_map(df, 10)
    assert result.trades, "强势阶段应有成交"
    assert all(regime.get(t.buy_date) for t in result.trades), "弱市阶段不得开新仓"
    # 末段弱势（指数跌破 MA10 且不再收复）没有买入
    last_on = max(d for d, ok in regime.items() if ok)
    assert last_on < days[-1]
    assert all(t.buy_date <= last_on for t in result.trades)
    assert any("市场过滤" in x for x in logs)

    # 关闭过滤后，末段弱势里也会开仓
    off = params.model_copy(update={"universe": UniverseParams(
        exclude_st=False, min_list_days=0, min_amount_wan=0, regime_filter=False)})
    result_off = BacktestEngine(params=off).run(df, passed=all_passed)
    assert any(t.buy_date > last_on for t in result_off.trades)


def test_account_stop_cooldown_resumes_trading():
    """账户熔断冷却期后可恢复开仓；默认 0 时不恢复。"""
    from backend.app.core.backtest.engine import BacktestEngine
    from backend.app.core.strategy.params import RiskParams, StrategyParams

    start = date(2025, 1, 1)
    rows = []
    closes = [10.0, 8.5, 8.5, 8.6, 8.7]
    for i, price in enumerate(closes):
        pct = 0.0 if i == 0 else (price / closes[i - 1] - 1) * 100
        rows.append({"ts_code": "300001.SZ", "trade_date": start + timedelta(days=i),
                     "open": price, "high": price * 1.001, "low": price * 0.999,
                     "close": price, "pct_chg": pct})
    df = pd.DataFrame(rows)
    days = sorted(df["trade_date"])
    passed = {("300001.SZ", d) for d in days}

    def run(cooldown):
        params = StrategyParams(
            risk=RiskParams(
                stop_loss_pct=50, take_profit_pct=100, max_hold_days=1,
                max_open_positions=1, min_days_between_entries=0,
                cooldown_days_after_loss=0, account_stop_pct=12,
                account_stop_cooldown_days=cooldown,
            ),
            universe=UniverseParams(exclude_st=False, min_list_days=0,
                                    min_amount_wan=0, regime_filter=False),
        )
        return BacktestEngine(params=params).run(df, passed=passed)

    no_resume = run(0)
    assert len(no_resume.trades) == 1  # 触发熔断后不再开仓
    resumed = run(1)
    assert len(resumed.trades) >= 2    # 冷却 1 天后恢复
    assert any(t.buy_date > days[1] for t in resumed.trades)
