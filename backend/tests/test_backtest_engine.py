"""回测引擎单元测试：重点验证卖出触发口径与成本计入。"""

from datetime import date

import pandas as pd

from backend.app.core.backtest.costs import CostConfig, buy_cost, sell_cost
from backend.app.core.backtest.engine import BacktestEngine
from backend.app.core.backtest.models import Position
from backend.app.core.strategy.params import RiskParams, StrategyParams


def make_position(buy=10.0):
    return Position(
        ts_code="000001.SZ", buy_date=date(2025, 1, 2), buy_price=buy, shares=1000,
        stop_loss_price=9.5, take_profit_price=11.2,
    )


def test_take_profit_triggered_by_high():
    eng = BacktestEngine()
    bar = pd.Series({"high": 11.5, "low": 10.1, "close": 11.0})
    reason, price = eng._check_exit(make_position(), bar)
    assert reason == "止盈"
    assert price < 11.2  # 扣了滑点


def test_stop_loss_triggered_by_low():
    eng = BacktestEngine()
    bar = pd.Series({"high": 10.2, "low": 9.4, "close": 9.6})
    reason, price = eng._check_exit(make_position(), bar)
    assert reason == "止损"


def test_same_day_both_triggers_conservative_stop_first():
    """同日最高触及止盈、最低触及止损 —— 必须保守按止损先。"""
    eng = BacktestEngine()
    bar = pd.Series({"high": 12.0, "low": 9.0, "close": 10.0})
    reason, price = eng._check_exit(make_position(), bar)
    assert reason == "止损"


def test_no_trigger_returns_none():
    eng = BacktestEngine()
    bar = pd.Series({"high": 10.5, "low": 9.8, "close": 10.1})
    reason, _ = eng._check_exit(make_position(), bar)
    assert reason is None


def test_max_hold_days_exit():
    params = StrategyParams(risk=RiskParams(max_hold_days=3))
    eng = BacktestEngine(params=params)
    pos = make_position()
    pos.hold_days = 3
    bar = pd.Series({"high": 10.5, "low": 9.8, "close": 10.1})
    reason, _ = eng._check_exit(pos, bar)
    assert reason == "到期"


def test_cost_breakdown():
    cfg = CostConfig()
    b = buy_cost(100000, cfg)
    s = sell_cost(100000, cfg)
    assert b.stamp_tax == 0.0           # 买入无印花税
    assert abs(b.commission - 30.0) < 1e-6   # 万三
    assert abs(s.stamp_tax - 50.0) < 1e-6    # 印花税万五（2023-08-28 起减半）
    assert abs(b.transfer_fee - 1.0) < 1e-6  # 过户费 0.001% 双向
    assert abs(s.transfer_fee - 1.0) < 1e-6
    assert s.total > b.total


def test_end_to_end_runs_without_error():
    """端到端：构造一段日线，跑通回测，权益曲线非空。"""
    rows = []
    start = date(2025, 1, 1)
    for i in range(40):
        d = date.fromordinal(start.toordinal() + i)
        base = 8.0 + i * 0.05
        rows.append({
            "ts_code": "000001.SZ", "trade_date": d,
            "open": base, "high": base + 0.3, "low": base - 0.3, "close": base,
        })
    df = pd.DataFrame(rows)
    result = BacktestEngine().run(df)
    assert len(result.equity_curve) == 40
    assert result.final_equity > 0


def _reference_run(data, params=None):
    """旧版全表扫描实现，作为正确性参照（慢，仅测试用）。"""
    from backend.app.core.strategy.filters import screen
    from backend.app.core.backtest.models import Account
    from backend.app.core.backtest.engine import DailyEquity

    account = Account(1_000_000.0)
    data = data.copy()
    data["trade_date"] = pd.to_datetime(data["trade_date"]).dt.date
    engine = BacktestEngine(params=params)
    days = sorted(data["trade_date"].unique())
    by_day = {day: group for day, group in data.groupby("trade_date")}
    curve = []
    for day in days:
        today = by_day[day]
        for code, pos in list(account.positions.items()):
            row = today[today["ts_code"] == code]
            if row.empty:
                continue
            bar = row.iloc[0]
            pos.hold_days += 1
            reason, price = engine._check_exit(pos, bar)
            if reason:
                engine._close_position(account, pos, reason, price, day)
        for code, today_rows in today.groupby("ts_code"):
            if code in account.positions:
                continue
            hist = data[(data["ts_code"] == code) & (data["trade_date"] <= day)]
            if hist.empty:
                continue
            result = screen(code, day, hist, engine.params, None, None)
            if not result.passed:
                continue
            close = float(today_rows.iloc[0]["close"])
            if close <= 0:
                continue
            engine._open_position(account, code, day, close, result)
        close_by_code = dict(zip(today["ts_code"], today["close"]))
        prices = {c: float(close_by_code[c]) for c in account.positions if c in close_by_code}
        curve.append(DailyEquity(day, account.total_equity(prices)))
    return curve, account.trades


def test_optimized_engine_matches_reference():
    """优化版结果须与旧全表扫描版完全一致（曲线+交易明细）。"""
    rows = []
    start = date(2025, 1, 1)
    # 两只票：一只先跌后涨（可入选），一只平稳（不入选）
    for i in range(60):
        d = date.fromordinal(start.toordinal() + i)
        p1 = 20 - i * 0.25 if i < 40 else 10 + (i - 40) * 0.4
        rows.append({"ts_code": "000001.SZ", "trade_date": d,
                     "open": p1, "high": p1 + 0.3, "low": p1 - 0.3, "close": p1})
        p2 = 10.0 + (i % 3) * 0.01
        rows.append({"ts_code": "000002.SZ", "trade_date": d,
                     "open": p2, "high": p2 + 0.05, "low": p2 - 0.05, "close": p2})
    df = pd.DataFrame(rows)

    # 参照实现没有新加的"少出手/账户熔断"限制，测试时用宽松参数关闭它们
    loose = RiskParams(
        max_open_positions=99, min_days_between_entries=0,
        cooldown_days_after_loss=0, account_stop_pct=0,
    )
    params = StrategyParams(risk=loose)
    ref_curve, ref_trades = _reference_run(df, params)
    new = BacktestEngine(params=params).run(df)

    assert [e.equity for e in new.equity_curve] == [e.equity for e in ref_curve]
    assert [(t.ts_code, t.buy_date, t.sell_date, round(t.pnl, 6)) for t in new.trades] == \
           [(t.ts_code, t.buy_date, t.sell_date, round(t.pnl, 6)) for t in ref_trades]



def test_batch_screen_matches_single_screen():
    """批量向量化筛选须与逐票 screen 通过集合一致。"""
    from datetime import date as D
    from backend.app.core.strategy.filters import screen
    from backend.app.core.strategy.screen_batch import passed_set
    import pandas as pd

    rows = []
    start = D(2025, 1, 1)
    for code, shape in [("000001.SZ", "dip"), ("000002.SZ", "flat"), ("000003.SZ", "rise")]:
        for i in range(70):
            d = D.fromordinal(start.toordinal() + i)
            if shape == "dip":
                p = 20 - i * 0.3 if i < 40 else 10 + (i - 40) * 0.5
            elif shape == "rise":
                p = 10 + i * 0.2
            else:
                p = 10 + (i % 4) * 0.02
            rows.append({"ts_code": code, "trade_date": d,
                         "open": p, "high": p + 0.2, "low": p - 0.2, "close": p})
    df = pd.DataFrame(rows)

    batch = passed_set(df)
    single = set()
    for code, g in df.groupby("ts_code"):
        g = g.sort_values("trade_date")
        for i in range(len(g)):
            hist = g.iloc[:i + 1]
            if screen(code, g.iloc[i]["trade_date"], hist, __import__("backend.app.core.strategy.params", fromlist=["StrategyParams"]).StrategyParams()).passed:
                single.add((code, g.iloc[i]["trade_date"]))
    assert batch == single, f"差异: batch-only={batch-single}, single-only={single-batch}"


def test_precomputed_passed_set_used():
    """传入预计算信号时不再重算筛选，结果应与自动计算一致。"""
    from datetime import date as D
    from backend.app.core.strategy.screen_batch import passed_set

    rows = []
    start = D(2025, 1, 1)
    for i in range(60):
        d = D.fromordinal(start.toordinal() + i)
        p = 20 - i * 0.3 if i < 40 else 10 + (i - 40) * 0.5
        rows.append({"ts_code": "000001.SZ", "trade_date": d,
                     "open": p, "high": p + 0.2, "low": p - 0.2, "close": p})
    df = pd.DataFrame(rows)
    engine = BacktestEngine()
    auto = engine.run(df)
    manual = engine.run(df, passed=passed_set(df, engine.params))
    assert [e.equity for e in auto.equity_curve] == [e.equity for e in manual.equity_curve]


def _two_stock_frame(days=6):
    rows = []
    start = date(2025, 1, 1)
    for i in range(days):
        d = date.fromordinal(start.toordinal() + i)
        for code, price in [("000001.SZ", 10.0), ("000002.SZ", 20.0)]:
            rows.append({"ts_code": code, "trade_date": d,
                         "open": price, "high": price + 0.1,
                         "low": price - 0.1, "close": price})
    return pd.DataFrame(rows)


def test_max_open_positions_limits_trades():
    """同时最多持 1 只：同一天有两个信号也只买一只。"""
    from backend.app.core.strategy.params import RiskParams
    df = _two_stock_frame()
    d1 = date(2025, 1, 1)
    passed = {("000001.SZ", d1), ("000002.SZ", d1)}
    params = StrategyParams(risk=RiskParams(
        max_open_positions=1, min_days_between_entries=0,
        cooldown_days_after_loss=0, account_stop_pct=0, max_hold_days=2,
    ))
    result = BacktestEngine(params=params).run(df, passed=passed)
    assert len(result.trades) == 1


def test_min_interval_prevents_frequent_entries():
    """两次买入至少隔 N 天：天天有信号也不会天天买。"""
    from backend.app.core.strategy.params import RiskParams
    df = _two_stock_frame()
    passed = set()
    for i in range(6):
        passed.add(("000001.SZ", date.fromordinal(date(2025, 1, 1).toordinal() + i)))
    params = StrategyParams(risk=RiskParams(
        max_open_positions=1, min_days_between_entries=10,
        cooldown_days_after_loss=0, account_stop_pct=0, max_hold_days=2,
    ))
    result = BacktestEngine(params=params).run(df, passed=passed)
    assert len(result.trades) == 1


def test_account_stop_liquidates_and_halts():
    """账户回撤超过阈值：全部平仓，且之后不再开仓。"""
    from backend.app.core.strategy.params import RiskParams
    rows = []
    start = date(2025, 1, 1)
    for i in range(5):
        d = date.fromordinal(start.toordinal() + i)
        price = 10.0 if i == 0 else 7.0
        rows.append({"ts_code": "000001.SZ", "trade_date": d,
                     "open": price, "high": price + 0.1,
                     "low": price - 0.1, "close": price})
    df = pd.DataFrame(rows)
    all_days = set(df["trade_date"])
    passed = {("000001.SZ", d) for d in all_days}
    params = StrategyParams(risk=RiskParams(
        max_open_positions=1, min_days_between_entries=0,
        cooldown_days_after_loss=0, account_stop_pct=10,
        stop_loss_pct=50, take_profit_pct=100, max_hold_days=100,
    ))
    result = BacktestEngine(params=params).run(df, passed=passed)
    assert len(result.trades) == 1
    assert result.trades[0].exit_reason == "账户止损"


def test_trailing_stop_locks_profit():
    """开启移动止损后：涨上去再回落超过阈值就离场，而不是等固定止损。"""
    rows = []
    start = date(2025, 1, 1)
    prices = [
        (10.0, 10.1, 9.9, 10.0),    # 买入日
        (12.0, 15.0, 11.8, 14.0),   # 涨到 15，持有期最高价抬到 15
        (13.6, 13.7, 13.2, 13.4),   # 从 15 回落 > 10%（止损线上移到 13.5），触发离场
    ]
    for i, (o, h, l, c) in enumerate(prices):
        rows.append({"ts_code": "X", "trade_date": date.fromordinal(start.toordinal() + i),
                     "open": o, "high": h, "low": l, "close": c})
    df = pd.DataFrame(rows)
    d0 = df["trade_date"].iloc[0]
    params = StrategyParams(risk=RiskParams(
        stop_loss_pct=5, take_profit_pct=100, trailing_stop_pct=10,
        max_hold_days=100, max_open_positions=1, min_days_between_entries=0,
        cooldown_days_after_loss=0, account_stop_pct=0,
    ))
    result = BacktestEngine(params=params).run(df, passed={("X", d0)})
    assert len(result.trades) == 1
    trade = result.trades[0]
    assert trade.exit_reason == "止损"
    assert trade.sell_price > 13.0  # 按上移后的 13.5 成交，而不是固定止损 9.5


def test_position_size_allows_multiple_positions():
    """单笔仓位比例调小后，同时持有 2 只票成为可能。"""
    df = _two_stock_frame(days=6)
    days = sorted(df["trade_date"].unique())
    passed = {("000001.SZ", days[0]), ("000002.SZ", days[1])}
    params = StrategyParams(risk=RiskParams(
        max_open_positions=2, position_size_pct=40,
        min_days_between_entries=0, cooldown_days_after_loss=0,
        account_stop_pct=0, max_hold_days=2, stop_loss_pct=50, take_profit_pct=100,
    ))
    result = BacktestEngine(params=params).run(df, passed=passed)
    assert {t.ts_code for t in result.trades} == {"000001.SZ", "000002.SZ"}
    # 每笔只用约 40% 资金，而不是一把梭
    first = result.trades[0]
    assert first.buy_price * first.shares < 0.5 * 1_000_000


def test_support_break_exit():
    """开启跌破支撑位离场：跌破前 N 日低点就卖，优先于远得多的固定止损。"""
    from backend.app.core.strategy.params import PriceParams

    rows = []
    start = date(2025, 1, 1)
    bars = [
        (10.0, 10.1, 9.8, 10.0),   # day0
        (10.0, 10.1, 9.8, 10.0),   # day1
        (10.0, 10.1, 9.8, 10.0),   # day2
        (10.0, 10.1, 9.8, 10.0),   # day3 买入日
        (9.9, 9.95, 9.5, 9.7),     # day4 跌破支撑 9.8，按 min(9.8, 开盘9.9) 成交
    ]
    for i, (o, h, l, c) in enumerate(bars):
        rows.append({"ts_code": "X", "trade_date": date.fromordinal(start.toordinal() + i),
                     "open": o, "high": h, "low": l, "close": c})
    df = pd.DataFrame(rows)
    days = sorted(df["trade_date"])
    params = StrategyParams(
        price=PriceParams(support_window=3, exit_on_support_break=True),
        risk=RiskParams(stop_loss_pct=50, take_profit_pct=100, max_hold_days=100,
                        max_open_positions=1, min_days_between_entries=0,
                        cooldown_days_after_loss=0, account_stop_pct=0),
    )
    result = BacktestEngine(params=params).run(df, passed={("X", days[3])})
    assert len(result.trades) == 1
    trade = result.trades[0]
    assert trade.exit_reason == "支撑止损"
    assert trade.sell_price < 9.8 and trade.sell_price > 9.7  # 9.8 扣滑点

    # 关掉开关时，同一段数据应触发 50% 的固定止损而不是支撑止损（跌不到 50% 则持有到期）
    base_params = StrategyParams(
        price=PriceParams(support_window=3, exit_on_support_break=False),
        risk=params.risk,
    )
    base_result = BacktestEngine(params=base_params).run(df, passed={("X", days[3])})
    assert all(t.exit_reason != "支撑止损" for t in base_result.trades)


def test_log_records_signal_buy_and_sell_prices():
    """on_log 逐笔记录：信号统计、开始模拟、买入价与止盈止损线、卖出原因与盈亏。"""
    rows = []
    start = date(2025, 1, 1)
    bars = [
        (10.0, 10.1, 9.9, 10.0),   # 买入日（passed 注入）
        (10.6, 11.5, 10.5, 11.2),  # 最高 11.5 突破止盈 11.0
        (11.0, 11.2, 10.8, 11.0),
    ]
    for i, (o, h, l, c) in enumerate(bars):
        rows.append({"ts_code": "X", "trade_date": date.fromordinal(start.toordinal() + i),
                     "open": o, "high": h, "low": l, "close": c})
    df = pd.DataFrame(rows)
    days = sorted(df["trade_date"])
    params = StrategyParams(risk=RiskParams(
        stop_loss_pct=5, take_profit_pct=10, max_hold_days=10,
        max_open_positions=1, min_days_between_entries=0,
        cooldown_days_after_loss=0, account_stop_pct=0,
    ))
    logs: list[str] = []
    result = BacktestEngine(params=params).run(
        df, passed={("X", days[0])}, on_log=logs.append,
    )
    assert len(result.trades) == 1
    text = "\n".join(logs)
    assert "选股筛选完成：区间内共有 1 个「股票-交易日」通过筛选" in text
    assert "开始逐日模拟：共 3 个交易日" in text
    buy = next(x for x in logs if " 买入 " in x)
    assert "收盘价 10.00" in buy and "成交价" in buy
    assert "止盈 11.0" in buy and "止损 9.50" in buy
    sell = next(x for x in logs if " 卖出 " in x)
    assert "（止盈）" in sell and "成交价" in sell and "盈亏 +" in sell
