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
RISKS = [
    (12.0, 5.0, 10),    # 当前默认
    (15.0, 8.0, 10),
    (18.0, 10.0, 15),
    (10.0, 4.0, 10),
    (20.0, 8.0, 20),
    (15.0, 6.0, 15),
]

MIN_TRADES = 10
OUT_DIR = Path("output")


def make_params(sel, risk) -> StrategyParams:
    name, deviation, drawdown, gain = sel
    tp, sl, hold = risk
    p = StrategyParams()
    p.trend.max_deviation_pct = deviation
    p.position.min_drawdown_pct = drawdown
    p.position.max_recent_gain_pct = gain
    p.risk.take_profit_pct = tp
    p.risk.stop_loss_pct = sl
    p.risk.max_hold_days = hold
    return p


def label(sel, risk) -> str:
    _, deviation, drawdown, gain = sel
    tp, sl, hold = risk
    return f"偏离{deviation:g}/回撤{drawdown:g}/涨幅{gain:g} | 止盈{tp:g} 止损{sl:g} 持有{hold}"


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

    # 2. 取训练期前 3 名做样本外验证（不重新在验证集上挑参数）
    finalists = train_results[:3]
    valid_results = []
    for r in finalists:
        sel = r["sel"]
        p = periods["valid"]
        if sel[0] not in p["passed"]:
            p["passed"][sel[0]] = passed_set(p["frame"], make_params(sel, r["risk"]))
        v = evaluate(p["frame"], make_params(sel, r["risk"]), p["passed"][sel[0]])
        v.update(label=r["label"], train=r, sel=sel, risk=r["risk"])
        v["score"] = score(v)
        valid_results.append(v)

    valid_results.sort(key=lambda r: r["score"], reverse=True)
    print("\n=== 样本外验证（2025，未参与调参）===", flush=True)
    for i, r in enumerate(valid_results, 1):
        print(f"{i}. {r['label']:<44} {fmt(r)} "
              f"(训练期 {fmt(r['train'])})", flush=True)

    # 3. 最新区间检验（2026，完全独立）
    best = valid_results[0]
    sel = best["sel"]
    p = periods["test"]
    p["passed"][sel[0]] = passed_set(p["frame"], make_params(sel, best["risk"]))
    test_row = evaluate(p["frame"], make_params(sel, best["risk"]), p["passed"][sel[0]])
    print(f"\n=== 最新区间检验（2026-01-01 ~ 2026-12-18）===", flush=True)
    print(f"最佳参数：{best['label']}")
    print(f"训练期：{fmt(best['train'])}")
    print(f"样本外：{fmt(best)}")
    print(f"最新期：{fmt(test_row)}")

    robust = (best["ret"] > 0 and test_row["ret"] > 0 and
              best["trades"] >= MIN_TRADES and test_row["trades"] >= MIN_TRADES)
    print(f"\n结论：{'三段一致为正，参数具稳健性' if robust else '未能通过样本外/最新期检验，不应采用该参数'}",
          flush=True)

    # 4. 保存完整结果，便于复查（output/ 已被 gitignore）
    OUT_DIR.mkdir(exist_ok=True)
    out = OUT_DIR / f"tune_{date.today():%Y%m%d}.csv"
    with out.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(["阶段", "参数", "总收益率%", "胜率%", "最大回撤%", "交易笔数", "score"])
        for r in train_results:
            writer.writerow(["train", r["label"], r["ret"], r["win"], r["mdd"], r["trades"], r["score"]])
        for r in valid_results:
            writer.writerow(["valid", r["label"], r["ret"], r["win"], r["mdd"], r["trades"], r["score"]])
        writer.writerow(["test", best["label"], test_row["ret"], test_row["win"],
                         test_row["mdd"], test_row["trades"], score(test_row)])
    print(f"完整结果已保存：{out}（耗时 {time.time()-started:.0f}s）", flush=True)


if __name__ == "__main__":
    main()
