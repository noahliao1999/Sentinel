"""大盘宏观快照：指数与量能、资金流向、海外与美联储（按目标日取真实历史数据）。

数据源：东方财富公开历史接口，全部按目标日对齐，严格防未来函数。
- 指数：上证指数 / 深证成指 / 创业板指的历史 K 线，涨跌幅由相邻两日收盘计算，
  两市成交额 = 沪市 + 深市，量能环比 = 当日 / 前一日 - 1。
- 资金流向：大盘主力净流入（元）与净占比；北向资金净买入交易所已停止披露、
  融资余额报表已下线，这两项明确降级为 unavailable，不编造数值。
- 海外：美元指数、恒生指数、美股三大指数涨跌幅；美债 2/5/10/30 年收益率与
  日变动（bp）、10Y-2Y 利差、中美 10 年期利差（美联储加降息传导的关键变量）。
- 消息面由 news_service.macro_news / fed_news 提供；情绪结构由 API 层复用 sentiment 补齐。

任何单项接口失败都只降级该项并给出 note，不影响其他指标。
"""

from __future__ import annotations

from datetime import date
from functools import lru_cache

import httpx

UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
      "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36")
TIMEOUT = 8.0
KLINE_URL = "https://push2his.eastmoney.com/api/qt/stock/kline/get"
FFLOW_URL = "https://push2his.eastmoney.com/api/qt/stock/fflow/daykline/get"
TREASURY_URL = "https://datacenter-web.eastmoney.com/api/data/v1/get"
INDICES = [("上证指数", "1.000001"), ("深证成指", "0.399001"), ("创业板指", "0.399006")]
# 海外指数：美元指数、恒生、美股三大（目标日按各市场当地交易日对齐）
OVERSEAS = [("美元指数", "100.UDI"), ("恒生指数", "100.HSI"),
            ("道琼斯", "100.DJIA"), ("标普500", "100.SPX"), ("纳斯达克", "100.NDX")]
# 东财「中美国债收益率」报表字段：美债 2/5/10/30 年、10Y-2Y；中债 10 年
US_YIELD_FIELDS = [("美债2年", "EMG00001306"), ("美债5年", "EMG00001308"),
                   ("美债10年", "EMG00001310"), ("美债30年", "EMG00001312")]
US_SPREAD_FIELD = "EMG01339436"
CN_10Y_FIELD = "EMM00166466"


def _compact(day_iso: str) -> str:
    return day_iso.replace("-", "")


def _get_json(url: str, params: dict) -> dict:
    resp = httpx.get(url, params=params, headers={"User-Agent": UA, "Referer": "https://quote.eastmoney.com/"},
                     timeout=TIMEOUT)
    resp.raise_for_status()
    return resp.json()


def _kline(secid: str, day_iso: str, n: int = 6) -> list[dict]:
    """返回截至目标日（含）的日 K 线，字段：日期/开/收/高/低/量/额。"""
    data = _get_json(KLINE_URL, {
        "secid": secid, "fields1": "f1,f2,f3",
        "fields2": "f51,f52,f53,f54,f55,f56,f57",
        "klt": 101, "fqt": 1, "end": _compact(day_iso), "lmt": n,
    })
    rows = ((data.get("data") or {}).get("klines") or [])
    out = []
    for line in rows:
        p = line.split(",")
        if len(p) < 7:
            continue
        try:
            out.append({"day": p[0], "close": float(p[2]), "amount": float(p[6])})
        except ValueError:
            continue
    return out


def _indices_block(day_iso: str) -> dict:
    items, errs = [], []
    amount_pairs = {}
    for name, secid in INDICES:
        try:
            ks = _kline(secid, day_iso)
            hit = next((k for k in ks if k["day"] == day_iso), None)
            if not hit:
                errs.append(f"{name}目标日无K线")
                continue
            idx = ks.index(hit)
            prev = ks[idx - 1] if idx > 0 else None
            pct = round((hit["close"] / prev["close"] - 1) * 100, 2) if prev else None
            items.append({"名称": name, "收盘": round(hit["close"], 2),
                          "涨跌幅%": pct, "成交额亿元": round(hit["amount"] / 1e8, 1)})
            if name in ("上证指数", "深证成指"):
                amount_pairs[name] = (hit["amount"], prev["amount"] if prev else None)
        except Exception as exc:
            errs.append(f"{name}:{type(exc).__name__}")
    # 两市成交额与量能环比（沪 + 深）
    total = sum(v[0] for v in amount_pairs.values()) if len(amount_pairs) == 2 else None
    prev_total = (sum(v[1] for v in amount_pairs.values())
                  if len(amount_pairs) == 2 and all(v[1] is not None for v in amount_pairs.values()) else None)
    volume = {
        "两市成交额亿元": round(total / 1e8, 1) if total is not None else None,
        "量能环比%": round((total / prev_total - 1) * 100, 1)
                    if total is not None and prev_total else None,
    }
    return {
        "available": bool(items), "indices": items, "volume": volume,
        "source": "东方财富·指数历史K线",
        "note": ("；".join(errs) + "（该项已降级）" if errs else "按目标日真实历史K线计算，非实时行情"),
    }


def _funds_block(day_iso: str) -> dict:
    main, errs = None, []
    try:
        data = _get_json(FFLOW_URL, {
            "secid": "1.000001", "fields1": "f1,f2,f3,f7",
            "fields2": "f51,f52,f53,f54,f55,f56,f57",
            "klt": 101, "lmt": 6,
        })
        for line in ((data.get("data") or {}).get("klines") or []):
            p = line.split(",")
            if p[0] == day_iso and len(p) >= 7:
                main = {"主力净流入亿元": round(float(p[1]) / 1e8, 1),
                        "主力净占比%": float(p[6])}
                break
        if main is None:
            errs.append("目标日无大盘资金流数据")
    except Exception as exc:
        errs.append(f"主力资金流:{type(exc).__name__}")
    return {
        "available": main is not None,
        "main_flow": main,
        "northbound": {
            "available": False, "value": None,
            "note": "沪深股通每日净买入额自 2024-08 起已停止披露，接口仅返回成交总额，避免误用不取。",
        },
        "margin": {
            "available": False, "value": None,
            "note": "融资余额历史报表接口已下线，暂无法取数，已降级为空。",
        },
        "source": "东方财富·大盘资金流历史",
        "note": "；".join(errs) if errs else "主力净流入为沪市大盘口径，非全市场精确值，仅供参考",
    }


def _overseas_indices(day_iso: str) -> tuple[list[dict], list[str]]:
    """美元指数/恒生/美股三大按目标日涨跌幅。"""
    items, errs = [], []
    for name, secid in OVERSEAS:
        try:
            ks = _kline(secid, day_iso)
            hit = next((k for k in ks if k["day"] == day_iso), None)
            if not hit:
                errs.append(f"{name}目标日无K线")
                continue
            idx = ks.index(hit)
            prev = ks[idx - 1] if idx > 0 else None
            pct = round((hit["close"] / prev["close"] - 1) * 100, 2) if prev else None
            items.append({"名称": name, "收盘": round(hit["close"], 2), "涨跌幅%": pct})
        except Exception as exc:
            errs.append(f"{name}:{type(exc).__name__}")
    return items, errs


def _treasury_block(day_iso: str) -> dict:
    """美债收益率与日变动（bp），按目标日及之前最近两个交易日计算。"""
    try:
        data = _get_json(TREASURY_URL, {
            "reportName": "RPTA_WEB_TREASURYYIELD", "columns": "ALL",
            "sortColumns": "SOLAR_DATE", "sortTypes": -1,
            "pageSize": 12, "pageNumber": 1,
            "filter": f"(SOLAR_DATE<='{day_iso}')",
        })
        rows = ((data.get("result") or {}).get("data") or [])
    except Exception as exc:
        return {"available": False, "yields": [], "note": f"美债收益率:{type(exc).__name__}（已降级）"}
    rows = [r for r in rows if str(r.get("SOLAR_DATE") or "")[:10] <= day_iso]
    rows.sort(key=lambda r: str(r.get("SOLAR_DATE") or ""), reverse=True)
    if not rows:
        return {"available": False, "yields": [], "note": "目标日及之前无美债收益率数据"}
    today = rows[0]
    prev = rows[1] if len(rows) > 1 else None

    def val(row: dict | None, key: str) -> float | None:
        if not row:
            return None
        try:
            return float(row[key])
        except (KeyError, TypeError, ValueError):
            return None

    yields = []
    for label, key in US_YIELD_FIELDS:
        cur, before = val(today, key), val(prev, key)
        if cur is None:
            continue
        change_bp = round((cur - before) * 100, 1) if before is not None else None
        yields.append({"期限": label, "收益率%": cur, "变动bp": change_bp})
    if not yields:
        return {"available": False, "yields": [], "note": "美债收益率字段解析为空"}

    spread = val(today, US_SPREAD_FIELD)
    us10, cn10 = val(today, "EMG00001310"), val(today, CN_10Y_FIELD)
    return {
        "available": True,
        "date": str(today.get("SOLAR_DATE") or "")[:10],
        "yields": yields,
        "spread_10y_2y": round(spread, 2) if spread is not None else None,
        "cn_us_10y_spread": (round(cn10 - us10, 2)
                             if cn10 is not None and us10 is not None else None),
        "source": "东方财富·中美国债收益率（数据来自美联储/中国债券信息网）",
        "note": "收益率与变动按目标日及前一交易日计算，非实时行情",
    }


def overseas_snapshot(day_iso: str) -> dict:
    """海外市场与美联储相关指标快照（供大盘情绪卡与 AI 研判共用）。"""
    items, errs = _overseas_indices(day_iso)
    treasury = _treasury_block(day_iso)
    return {
        "available": bool(items) or treasury["available"],
        "date": day_iso,
        "indices": items,
        "treasury": treasury,
        "source": "东方财富·海外指数历史K线 / 中美国债收益率",
        "note": ("；".join(errs) + "（该项已降级）" if errs else "按目标日真实历史数据，非实时行情"),
    }


@lru_cache(maxsize=64)
def macro_snapshot(day_iso: str) -> dict:
    """目标日大盘宏观快照（不含情绪结构与消息，由 API 层补齐）。"""
    return {
        "date": day_iso,
        "indices": _indices_block(day_iso),
        "funds": _funds_block(day_iso),
        "overseas": overseas_snapshot(day_iso),
        "note": "指数/资金流/海外均按目标日真实历史接口取数，非实时行情；不可用项已明确标注，未编造数值。",
    }
