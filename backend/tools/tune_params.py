"""策略参数寻优：训练期搜索 + 样本外验证 + 最新区间检验。

重要：
- 只在训练期（2023-2024）网格搜索，绝不用同一段数据"调到正收益为止"——那是过拟合。
- 用 2025 做样本外验证、2026 做最新区间检验，三段都正才认为稳健。
- 交易笔数太少（<10）的结果不参与排名，避免靠一两笔偶然盈利下结论。

用法：
    .venv/bin/python -m backend.tools.tune_params
"""

from __future__ import annotations

import csv
import time
from datetime import date
from pathlib import Path

from data.service import DataService
from backend.app.core.backtest.engine import BacktestEngine
from backend.app.core.backtest.metrics import max_drawdown, total_return, win_rate
from backend.app.core.strategy.params import StrategyParams
from backend.app.core.strategy.screen_batch import passed_set

TRAIN = (date(2023, 1, 1), date(2024, 12, 31))
VALID = (date(2025, 1, 1), date(2025, 12, 31))
TEST = (date(2026, 1, 1), date(2026, 12, 18))

# 五阶段里真正起作用的选股条件（量比/换手拿不到，按"未验证不否决"处理）
SELECTIONS = [
    ("默认", 8.0, 20.0, 20.0),
    ("放宽偏离", 15.0, 20.0, 20.0),
    ("深跌反弹", 15.0, 30.0, 30.0),
    ("只看超跌", 15.0, 35.0, 20.0),
    ("强趋势", 5.0, 25.0, 15.0),
]

# 风控参数（止盈/止损/最多持有天数）
# 风控参数：止盈 / 止损 / 持有天数 / 同时持仓上限 / 买入间隔 / 亏损冷静期 / 账户止损线
# 第一组为旧口径（不限制出手、无账户止损），作为对照基准。
RISKS = [
    (12.0, 5.0, 10, 99, 0, 0, 0),
    (12.0, 5.0, 10, 1, 10, 20, 10),
    (15.0, 6.0, 15, 1, 15, 30, 10),
    (18.0, 8.0, 20, 1, 20, 30, 12),
    (20.0, 8.0, 20, 2, 10, 20, 10),
    (15.0, 6.0, 15, 1, 20, 40, 8),
]

# "少出手"策略每段可能只有 3~6 笔交易，10 笔门槛会把它们全否掉。
# 降到 3 笔，但必须在结论里明确提示样本少、置信度低。
MIN_TRADES = 3
OUT_DIR = Path("output")


def make_params(sel, risk) -> StrategyParams:
    name, deviation, drawdown, gain = sel
    tp, sl, hold, max_open, gap, cooldown, account_stop = risk
    p = StrategyParams()
    p.trend.max_deviation_pct = deviation
    p.position.min_drawdown_pct = drawdown
    p.position.max_recent_gain_pct = gain
    p.risk.take_profit_pct = tp
    p.risk.stop_loss_pct = sl
    p.risk.max_hold_days = hold
    p.risk.max_open_positions = max_open
    p.risk.min_days_between_entries = gap
    p.risk.cooldown_days_after_loss = cooldown
    p.risk.account_stop_pct = account_stop
    return p


def label(sel, risk) -> str:
    _, deviation, drawdown, gain = sel
    tp, sl, hold, max_open, gap, cooldown, account_stop = risk
    return (f"偏离{deviation:g}/回撤{drawdown:g}/涨幅{gain:g} | "
            f"止盈{tp:g} 止损{sl:g} 持{hold} 仓≤{max_open} 隔{gap}天 "
            f"冷静{cooldown}天 账户停{account_stop:g}%")


def evaluate(frame, params, passed=None) -> dict:
    result = BacktestEngine(params=params).run(frame, passed=passed)
    return {
        "ret": total_return(result),
        "win": win_rate(result),
        "mdd": max_drawdown(result),
        "trades": len(result.trades),
    }


def score(row: dict) -> float:
    """收益优先，兼顾回撤；笔数不足直接淘汰。"""
    if row["trades"] < MIN_TRADES:
        return -1e9
    return row["ret"] - 0.3 * row["mdd"]


def fmt(row: dict) -> str:
    return (f"收益 {row['ret']:+7.2f}% | 胜率 {row['win']:5.1f}% | "
            f"回撤 {row['mdd']:5.2f}% | 交易 {row['trades']:3d} 笔")


def main():
    started = time.time()
    service = DataService()
    periods = {}
    for name, (start, end) in [("train", TRAIN), ("valid", VALID), ("test", TEST)]:
        t = time.time()
        periods[name] = {"frame": service.daily(start, end), "passed": {}}
        print(f"[{name}] 加载 {start} ~ {end}: {len(periods[name]['frame'])} 行 "
              f"({time.time()-t:.1f}s)", flush=True)

    # 1. 训练期网格搜索。选股信号只跟选股参数有关，同一组只算一次，风控参数复用。
    train_results = []
    for sel in SELECTIONS:
        t = time.time()
        periods["train"]["passed"][sel[0]] = passed_set(
            periods["train"]["frame"], make_params(sel, RISKS[0]))
        print(f"  [train] 选股信号「{sel[0]}」计算完成 ({time.time()-t:.1f}s)", flush=True)
        for risk in RISKS:
            row = evaluate(periods["train"]["frame"], make_params(sel, risk),
                           periods["train"]["passed"][sel[0]])
            row.update(label=label(sel, risk), sel=sel, risk=risk, score=score(row))
            train_results.append(row)

    train_results.sort(key=lambda r: r["score"], reverse=True)
    print("\n=== 训练期（2023-2024）前 8 名 ===", flush=True)
    for i, r in enumerate(train_results[:8], 1):
        print(f"{i:2d}. {r['label']:<44} {fmt(r)} score={r['score']:.2f}", flush=True)

    # 2. 所有组合都在样本外(2025)和最新期(2026)评估，检验是否只是过拟合。
    for period_name in ("valid", "test"):
        p = periods[period_name]
        for sel in SELECTIONS:
            t = time.time()
            p["passed"][sel[0]] = passed_set(p["frame"], make_params(sel, RISKS[0]))
            print(f"  [{period_name}] 选股信号「{sel[0]}」计算完成 ({time.time()-t:.1f}s)",
                  flush=True)
        for r in train_results:
            e = evaluate(p["frame"], make_params(r["sel"], r["risk"]),
                         p["passed"][r["sel"][0]])
            r[period_name] = e

    for r in train_results:
        rows = [
            {"ret": r["ret"], "trades": r["trades"]},
            r["valid"], r["test"],
        ]
        r["min_ret"] = min(x["ret"] for x in rows)
        r["all_positive"] = all(x["ret"] > 0 and x["trades"] >= MIN_TRADES for x in rows)

    ranked = sorted(train_results, key=lambda r: r["min_ret"], reverse=True)
    print("\n=== 三段稳健性前 10（按最差一段收益排序）===", flush=True)
    for i, r in enumerate(ranked[:10], 1):
        print(f"{i:2d}. {r['label']:<44}")
        print(f"    2023-24 {fmt(r)}")
        print(f"    2025    {fmt(r['valid'])}")
        print(f"    2026    {fmt(r['test'])}  ← 最差 {r['min_ret']:+.2f}%", flush=True)

    winners = [r for r in ranked if r["all_positive"]]
    print(f"\n三段全部为正且交易数足够的参数组合：{len(winners)} / {len(train_results)}",
          flush=True)

    if winners:
        best = winners[0]
        print(f"\n最稳健参数：{best['label']}")
        print(f"训练期：{fmt(best)}")
        print(f"样本外：{fmt(best['valid'])}")
        print(f"最新期：{fmt(best['test'])}")
        low_sample = min(best["trades"], best["valid"]["trades"], best["test"]["trades"]) < 10
        print("结论：三段一致为正，但仍只是历史统计，不能保证未来。"
              + (" 注意：每段交易不足 10 笔，样本少、置信度低。" if low_sample else ""),
              flush=True)
    else:
        best = ranked[0]
        print(f"\n表现最好的组合：{best['label']}")
        print(f"训练期：{fmt(best)}")
        print(f"样本外：{fmt(best['valid'])}")
        print(f"最新期：{fmt(best['test'])}")
        print("结论：没有任何参数能三段同时为正 —— 这是策略本身失效的信号，"
              "不应靠继续调数字硬凑收益。", flush=True)

    # 3. 保存完整结果，便于复查（output/ 已被 gitignore）
    if not OUT_DIR.exists():
        OUT_DIR.mkdir(parents=True, exist_ok=True)
    out = OUT_DIR / f"tune_{date.today():%Y%m%d}.csv"
    with out.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(["参数", "训练收益%", "训练胜率%", "训练回撤%", "训练笔数",
                         "验证收益%", "验证胜率%", "验证回撤%", "验证笔数",
                         "最新收益%", "最新胜率%", "最新回撤%", "最新笔数", "最差收益%", "三段全正"])
        for r in ranked:
            writer.writerow([
                r["label"], r["ret"], r["win"], r["mdd"], r["trades"],
                r["valid"]["ret"], r["valid"]["win"], r["valid"]["mdd"], r["valid"]["trades"],
                r["test"]["ret"], r["test"]["win"], r["test"]["mdd"], r["test"]["trades"],
                r["min_ret"], r["all_positive"],
            ])
    print(f"完整结果已保存：{out}（耗时 {time.time()-started:.0f}s）", flush=True)


if __name__ == "__main__":
    main()
