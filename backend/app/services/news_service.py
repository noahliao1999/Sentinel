"""公开资讯抓取：东方财富搜索接口，取个股新闻与宏观/政策快讯。

设计原则：
- 只取标题、时间、来源、摘要、链接，不落库，失败降级为空并在 note 标注来源。
- 严格防未来函数：只保留发布时间 <= 目标日 23:59:59 的条目，按时间倒序。
- 带超时与内存缓存，避免频繁请求；同一 (类型, 关键词, 交易日) 只抓一次。
- 这是公开网页资讯，非实时行情；仅供研究与大模型研判参考，不构成投资建议。
"""

from __future__ import annotations

import json
import re
from datetime import date, datetime
from functools import lru_cache

import httpx

SEARCH_URL = "https://search-api-web.eastmoney.com/search/jsonp"
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
      "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36")
TIMEOUT = 8.0
MAX_ITEMS = 8


def _search(keyword: str, page_size: int = 20) -> list[dict]:
    param = {
        "uid": "", "keyword": keyword, "type": ["cmsArticleWebOld"],
        "client": "web", "clientType": "web", "clientVersion": "curr",
        "param": {"cmsArticleWebOld": {
            "searchScope": "default", "sort": "time",
            "pageIndex": 1, "pageSize": page_size,
            "preTag": "", "postTag": "",
        }},
    }
    resp = httpx.get(SEARCH_URL, params={"cb": "cb", "param": json.dumps(param, ensure_ascii=False)},
                     headers={"User-Agent": UA, "Referer": "https://finance.eastmoney.com/"},
                     timeout=TIMEOUT)
    resp.raise_for_status()
    text = resp.text.strip()
    m = re.search(r"^[^(]+\((.*)\)\s*;?$", text, flags=re.S)
    payload = json.loads(m.group(1) if m else text)
    rows = ((payload.get("result") or {}).get("cmsArticleWebOld") or [])
    out = []
    for r in rows:
        title = (r.get("title") or "").strip()
        if not title:
            continue
        out.append({
            "time": (r.get("date") or "").strip(),
            "title": re.sub(r"<[^>]+>", "", title),
            "summary": re.sub(r"<[^>]+>", "", (r.get("content") or "").strip())[:220],
            "source": (r.get("mediaName") or "").strip(),
            "url": (r.get("url") or "").strip(),
        })
    return out


def _within(rows: list[dict], day_iso: str, limit: int) -> list[dict]:
    """只保留目标日及之前的条目（防未来函数），按时间倒序取前 limit 条。"""
    cutoff = f"{day_iso} 23:59:59"
    kept = [r for r in rows if r["time"] and r["time"] <= cutoff]
    kept.sort(key=lambda r: r["time"], reverse=True)
    # 同一标题去重
    seen, out = set(), []
    for r in kept:
        key = r["title"]
        if key in seen:
            continue
        seen.add(key)
        out.append(r)
        if len(out) >= limit:
            break
    return out


@lru_cache(maxsize=128)
def stock_news(code: str, day_iso: str, limit: int = MAX_ITEMS) -> dict:
    """个股相关公开新闻（按代码搜索），只含目标日及之前。"""
    pure = str(code).split(".")[0]
    try:
        rows = _search(pure)
        items = _within(rows, day_iso, limit)
        return {
            "available": bool(items),
            "source": "公开资讯·东方财富搜索",
            "keyword": pure, "day": day_iso, "items": items,
            "note": ("公开新闻标题与摘要，非实时行情；仅保留目标日及之前发布，供研究参考。"
                     if items else "目标日及之前未检索到该股公开新闻"),
        }
    except Exception as exc:
        return {"available": False, "source": "公开资讯·东方财富搜索",
                "keyword": pure, "day": day_iso, "items": [],
                "note": f"资讯抓取失败，已降级为空：{type(exc).__name__}"}


@lru_cache(maxsize=64)
def macro_news(day_iso: str, limit: int = MAX_ITEMS) -> dict:
    """宏观/政策/A股大盘公开新闻，只含目标日及之前。"""
    # 东财按时间倒序返回，目标日若是历史日，需翻足够多条才能覆盖到目标日之前。
    keywords = ["A股 政策 大盘", "央行 证监会 宏观", "A股 收盘 市场"]
    rows: list[dict] = []
    for kw in keywords:
        try:
            rows.extend(_search(kw, page_size=100))
        except Exception:
            continue
    items = _within(rows, day_iso, limit)
    return {
        "available": bool(items),
        "source": "公开资讯·东方财富搜索",
        "day": day_iso, "items": items,
        "note": ("宏观政策与市场快讯标题，非实时行情；仅保留目标日及之前发布。"
                 if items else "目标日及之前未检索到宏观快讯（或资讯源暂不可用）"),
    }


FED_KEYWORDS = ["美联储 加息 降息", "美联储 议息 利率决议", "美联储 鲍威尔 美元"]
# 标题需命中以下关键词才保留，避免搜索匹配到正文导致的无关条目
FED_TITLE_HINTS = ("美联储", "联储", "加息", "降息", "议息", "鲍威尔", "美债",
                   "美元指数", "美股", "非农", "CPI", "通胀", "点阵图")


def _fed_event(items: list[dict]) -> dict | None:
    """从标题里识别最近一条美联储政策相关表述（非官方决议原文，仅作线索）。"""
    for it in items:
        t = it["title"]
        if not any(k in t for k in ("美联储", "联储", "Fed")):
            continue
        if "加息" in t:
            stance = "加息"
        elif "降息" in t:
            stance = "降息"
        elif any(w in t for w in ("维持利率", "按兵不动", "维持不变")):
            stance = "维持"
        else:
            continue
        return {"stance": stance, "title": t, "time": it["time"]}
    return None


@lru_cache(maxsize=64)
def fed_news(day_iso: str, limit: int = MAX_ITEMS) -> dict:
    """美联储/海外宏观相关公开快讯，只含目标日及之前；附按标题识别的最近政策动向。"""
    rows: list[dict] = []
    for kw in FED_KEYWORDS:
        try:
            rows.extend(_search(kw, page_size=100))
        except Exception:
            continue
    rows = [r for r in rows if any(h in r["title"] for h in FED_TITLE_HINTS)]
    items = _within(rows, day_iso, limit)
    event = _fed_event(_within(rows, day_iso, 40))
    return {
        "available": bool(items),
        "source": "公开资讯·东方财富搜索",
        "day": day_iso, "items": items,
        "latest_event": event,
        "note": ("美联储/海外宏观快讯标题，仅保留目标日及之前；最新动向由标题识别，"
                 "需以官方决议为准。" if items else
                 "目标日及之前未检索到美联储相关快讯（或资讯源暂不可用）"),
    }
