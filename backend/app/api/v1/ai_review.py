"""个股大模型研判：把本地真实统计打包成结构化数据，交给用户自配的模型分析。

模型配置完全由用户在本机设置页填写（OpenAI 兼容接口），本模块只负责：
1. 汇总个股详情、涨停概率、三维因子、涨跌分布等真实统计；
2. 形成中文 prompt 并调用模型；
3. 原样返回模型文本，不替模型编造结论。

历史经验频率非预测，返回内容仅供研究参考。
"""

from __future__ import annotations

import json
from datetime import date

import httpx
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from ...core.analysis import market_macro, market_temperature, next_limit
from ...core.analysis import return_distribution as dist_module
from ...services import llm_store, news_service

router = APIRouter(prefix="/analysis/stock", tags=["个股详情"])

SYSTEM_PROMPT = (
    "你是 A 股短线交易研究员。用户会提供一只股票某交易日的本地真实日线统计、"
    "次日涨停经验概率、资金/技术/情绪三维分数、按同状态历史样本计算的次日涨幅分布，"
    "以及当日大盘环境（市场温度 0-100 八维度加权刻度、指数与量能、资金流向、情绪结构、"
    "海外市场与美债/美联储动态）和该股/大盘/美联储的公开消息面。"
    "请严格基于给出的数据做研判，不要编造没有提供的数值；消息面只作辅助参考，"
    "注意其发布时间不得晚于目标日。输出简洁的中文 markdown，包含："
    "① 次日上涨/下跌的概率判断与依据（引用具体数值）；"
    "② 资金面、技术面、情绪面各自的关键信号；"
    "③ 大盘环境对该股的影响（结合市场温度读数与分项、海外/美联储与消息面）；"
    "④ 风险提示与次日盯盘触发条件。"
    "明确说明历史概率是经验频率而非预测、消息面未经核实，不构成投资建议。控制在 550 字以内。"
)


MACRO_SYSTEM_PROMPT = (
    "你是 A 股宏观策略研究员。用户会提供某交易日的市场温度（0-100 综合刻度、四档定性与"
    "八维度分项得分）和大盘宏观快照（指数与量能、资金流向、情绪结构、海外市场与美债/美联储动态），"
    "以及该日及之前的公开消息面，可能附带一只相关个股的简要统计。"
    "请严格基于给出的数据，从宏观角度研判当日市场环境与风险偏好：结合市场温度读数判断情绪冷热与"
    "交易性价比，结合美元指数、美债收益率变动、美股与美联储加息/降息线索判断外部流动性与风险偏好，"
    "再落到 A 股（及关联个股，如有）。"
    "宏观与资金指标不可用项不要臆测；消息面未经核实，只作辅助。输出简洁中文 markdown，"
    "包含：① 市场温度读数、分档含义与最强/最弱分项；② 指数/量能与资金流向透露的市场状态；"
    "③ 情绪结构所处周期位置；④ 海外市场、美债与美联储动向及其传导；⑤ 消息面关键线索；"
    "⑥ 对次日操作的宏观约束与风险提示（如有关联个股，补充其宏观约束）。"
    "明确说明数据非实时、温度是经验刻度非预测、消息面未经核实、不构成投资建议。控制在 550 字以内。"
)


class AIReviewRequest(BaseModel):
    code: str = ""
    day: date | None = None
    dimensions: list[str] = []
    focus: str = "stock"  # stock=个股研判；macro=大盘宏观/市场温度解读（code 可为空）


def _views(code: str, target: date, dims: list[str]) -> list[dict]:
    """基准 + 单维度 + 用户所选组合的涨跌分布摘要。"""
    combos: list[list[str]] = [[]]
    for d in ("fund", "tech", "emotion"):
        combos.append([d])
    # 默认带上三维组合，让模型能直接比较单一维度与组合视角
    combo = dims or ["fund", "tech", "emotion"]
    if combo not in combos:
        combos.append(combo)
    out = []
    for c in combos:
        r = dist_module.distribution(code, target, c)
        if not r.get("available"):
            continue
        def bucket(label: str) -> dict | None:
            for b in r.get("buckets") or []:
                if b.get("label") == label:
                    return {"概率%": b.get("prob_pct"), "基准%": b.get("base_pct")}
            return None
        out.append({
            "视角": r.get("dimension_label"),
            "同档样本": r.get("samples"),
            "上涨%": r["up"]["prob_pct"],
            "下跌%": r["down"]["prob_pct"],
            "封板%": bucket("封板"),
            "9%+未封%": bucket("9%+未封"),
            "9%+跌停%": bucket("9%+跌停"),
        })
    return out


def _payload(detail: dict, dims: list[str]) -> dict:
    q = detail.get("quote") or {}
    stats = detail.get("stats") or {}
    odds = detail.get("odds") or {}
    factors = detail.get("factors") or {}
    pool = detail.get("pool_detail") or {}
    bars = detail.get("bars") or []
    return {
        "股票": {"代码": detail.get("code"), "名称": detail.get("name"),
                 "行业": detail.get("industry"), "交易日": detail.get("date")},
        "当日行情": {
            "收盘价": q.get("close"), "涨跌幅%": q.get("pct_chg"),
            "成交额万元": q.get("amount_wan"), "量比": q.get("vol_ratio"),
            "连板数": q.get("boards"), "一字板": q.get("one_word"),
            "T字板": q.get("t_word"), "收盘封涨停": q.get("sealed_up"),
        },
        "近期统计": {
            "5日涨幅%": stats.get("pct_5d"), "10日涨幅%": stats.get("pct_10d"),
            "20日涨幅%": stats.get("pct_20d"),
            "20日涨停次数": stats.get("limitup_20d"),
            "20日炸板次数": stats.get("broken_20d"),
            "20日最高连板": stats.get("max_boards_20d"),
            "20日均量比": stats.get("avg_vol_ratio_20d"),
            "股价相对20日均线%": stats.get("vs_ma20_pct"),
        },
        "次日涨停经验概率": {
            "概率%": odds.get("prob_pct"), "原始命中率%": odds.get("raw_rate_pct"),
            "全市场基准%": odds.get("base_rate_pct"), "样本数": odds.get("sample_count"),
            "统计口径": odds.get("level"), "95%区间": [odds.get("ci_low_pct"), odds.get("ci_high_pct")],
            "分层因子": odds.get("factors"),
        },
        "三维研判": {
            "综合分": factors.get("overall"),
            "维度": [
                {"名称": d.get("name"), "分数": d.get("score"), "等级": d.get("level"),
                 "分项": [{"名称": i.get("name"), "数值": i.get("value")}
                          for i in (d.get("items") or [])]}
                for d in (factors.get("dimensions") or [])
            ],
        },
        "次日涨幅分布": _views(detail.get("code", ""),
                                 date.fromisoformat(detail["date"]), dims),
        "当日榜单明细": ({
            "所属池": pool.get("pool"), "首次封板": pool.get("first_time"),
            "最后封板": pool.get("last_time"), "封单万元": pool.get("fund_wan"),
            "成交额万元": pool.get("amount_wan"), "开板次数": pool.get("open_times"),
            "连板数": pool.get("boards"), "涨停统计": pool.get("stat"),
        } if pool.get("available") else None),
        "最近日线": [
            {"日期": b.get("day"), "涨跌幅%": b.get("pct_chg"),
             "收盘": b.get("close"), "量比": b.get("vol_ratio"),
             "连板": b.get("boards"), "状态": b.get("state")}
            for b in bars[-10:]
        ],
    }


def _context_payload(code: str, target: date) -> dict:
    """个股当日的大盘宏观 + 消息面摘要；单项失败降级为空，不影响研判主体。"""
    day_iso = target.isoformat()
    macro = {}
    try:
        snap = market_macro.macro_snapshot(day_iso)
        overseas = snap.get("overseas") or {}
        treasury = overseas.get("treasury") or {}
        macro = {
            "指数与量能": {
                "指数": snap["indices"]["indices"],
                "量能": snap["indices"]["volume"],
            },
            "资金流向": {
                "主力净流入": snap["funds"]["main_flow"],
                "北向资金": {"可用": snap["funds"]["northbound"]["available"],
                             "说明": snap["funds"]["northbound"]["note"]},
                "融资余额": {"可用": snap["funds"]["margin"]["available"],
                             "说明": snap["funds"]["margin"]["note"]},
            },
            "海外与美联储": {
                "可用": overseas.get("available", False),
                "海外指数": overseas.get("indices") or [],
                "美债收益率": treasury.get("yields") or [],
                "10Y-2Y利差": treasury.get("spread_10y_2y"),
                "中美10年利差": treasury.get("cn_us_10y_spread"),
                "说明": overseas.get("note", ""),
            },
        }
    except Exception as exc:
        macro = {"note": f"大盘宏观数据获取失败：{type(exc).__name__}"}
    # 市场温度：0-100 八维度加权刻度，作为宏观研判的核心参考
    try:
        temp = market_temperature.snapshot(day_iso)
        if temp.get("available"):
            macro["市场温度"] = {
                "总分": temp.get("score"),
                "分档": temp.get("grade"),
                "较前一日": temp.get("change"),
                "摘要": temp.get("summary"),
                "分项": [
                    {"名称": d.get("name"), "权重": d.get("weight"),
                     "得分": d.get("score"), "读数": d.get("value")}
                    for d in (temp.get("dimensions") or []) if d.get("available")
                ],
                "说明": "0-100 八维度加权经验刻度，按目标日及之前数据计算，非预测",
            }
        else:
            macro["市场温度"] = {"可用": False, "说明": temp.get("note", "暂不可用")}
    except Exception as exc:
        macro["市场温度"] = {"可用": False, "说明": f"市场温度计算失败：{type(exc).__name__}"}
    if code:
        stock_n = news_service.stock_news(code, day_iso, limit=6)
    else:
        stock_n = {"available": False, "source": "未关联个股", "items": [],
                   "note": "本次为大盘情绪独立解读，未指定个股"}
    market_n = news_service.macro_news(day_iso, limit=6)
    fed_n = news_service.fed_news(day_iso, limit=6)
    return {
        "大盘宏观": macro,
        "个股消息面": {
            "可用": stock_n["available"], "来源": stock_n["source"],
            "新闻": [{"时间": i["time"], "标题": i["title"],
                      "摘要": i["summary"], "来源": i["source"]}
                     for i in stock_n["items"]],
        },
        "大盘消息面": {
            "可用": market_n["available"], "来源": market_n["source"],
            "新闻": [{"时间": i["time"], "标题": i["title"],
                      "摘要": i["summary"], "来源": i["source"]}
                     for i in market_n["items"]],
        },
        "美联储与海外消息面": {
            "可用": fed_n["available"], "来源": fed_n["source"],
            "最新动向": fed_n.get("latest_event"),
            "新闻": [{"时间": i["time"], "标题": i["title"],
                      "摘要": i["summary"], "来源": i["source"]}
                     for i in fed_n["items"]],
        },
        "说明": "消息面为公开网页资讯，可能未经核实，仅供辅助参考，不构成投资建议。",
    }


def _endpoint(base_url: str) -> str:
    base = base_url.rstrip("/")
    if base.endswith("/chat/completions"):
        return base
    # 智谱 /api/paas/v4、Kimi /v1、百炼 /compatible-mode/v1 等已带版本号的
    # OpenAI 兼容地址不能再补 /v1；只给裸域名补。
    last = base.rsplit("/", 1)[-1].lower()
    if last.startswith("v") and last[1:].isdigit():
        return base + "/chat/completions"
    return base + "/v1/chat/completions"


@router.post("/ai-review")
def ai_review(payload: AIReviewRequest):
    cfg = llm_store.load_config()
    if not cfg["base_url"] or not cfg["model"]:
        raise HTTPException(status_code=400, detail="尚未配置大模型，请先在设置中填写 API 地址与模型名")
    code = (payload.code or "").strip()
    focus = payload.focus if payload.focus in ("stock", "macro") else "stock"
    if focus != "macro" and not code:
        raise HTTPException(status_code=400, detail="code 不能为空")
    dims = [d for d in (payload.dimensions or []) if d in ("fund", "tech", "emotion")]

    from .stock_detail import _latest_data_day  # 延迟导入，避免路由初始化顺序耦合
    target = payload.day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")

    detail = None
    if focus == "macro":
        # 大盘情绪独立解读：不强制要求个股；带 code 时附带该股简要统计作关联参考
        data = {"交易日": target.isoformat(),
                "大盘与消息面": _context_payload(code, target)}
        if code:
            try:
                d = next_limit.detail(code, target, lookback_days=420, bars=30)
                if d.get("available"):
                    q = d.get("quote") or {}
                    detail = d
                    data["关联个股"] = {
                        "代码": d.get("code"), "名称": d.get("name"),
                        "行业": d.get("industry"),
                        "当日涨跌幅%": q.get("pct_chg"), "连板数": q.get("boards"),
                        "次日涨停经验概率%": (d.get("odds") or {}).get("prob_pct"),
                    }
            except Exception:
                detail = None
        date_text = target.isoformat()
    else:
        try:
            detail = next_limit.detail(code, target, lookback_days=420, bars=30)
        except Exception as exc:
            raise HTTPException(status_code=500, detail=f"计算个股详情失败：{exc}")
        if not detail.get("available"):
            raise HTTPException(status_code=400,
                                detail=detail.get("note") or "该股在目标日无可用行情")
        data = _payload(detail, dims)
        data["大盘与消息面"] = _context_payload(code, target)
        date_text = detail.get("date")

    user_prompt = (
        ("请从宏观角度解读以下大盘数据（市场温度与大盘指标为收盘后真实历史数据；"
         "消息面为目标日及之前的公开资讯）：\n"
         if focus == "macro" else
         "请分析以下个股数据（个股统计为收盘后本地真实日线；大盘指标按目标日取数；"
         "消息面为目标日及之前的公开资讯）：\n")
        + json.dumps(data, ensure_ascii=False, default=str)
    )
    headers = {"Content-Type": "application/json"}
    if cfg["api_key"]:
        headers["Authorization"] = f"Bearer {cfg['api_key']}"
    body = {
        "model": cfg["model"],
        "messages": [
            {"role": "system", "content": MACRO_SYSTEM_PROMPT if focus == "macro" else SYSTEM_PROMPT},
            {"role": "user", "content": user_prompt},
        ],
        "temperature": 0.3,
    }
    try:
        resp = httpx.post(_endpoint(cfg["base_url"]), json=body,
                          headers=headers, timeout=90.0)
    except httpx.HTTPError as exc:
        raise HTTPException(status_code=502, detail=f"连接大模型失败：{exc}")
    if resp.status_code >= 400:
        raise HTTPException(status_code=502,
                            detail=f"大模型返回错误（HTTP {resp.status_code}）：{resp.text[:300]}")
    try:
        choices = resp.json().get("choices") or []
        content = (choices[0].get("message") or {}).get("content") or ""
    except ValueError:
        raise HTTPException(status_code=502, detail="大模型返回的不是有效 JSON")
    if not content.strip():
        raise HTTPException(status_code=502, detail="大模型返回了空内容")

    return {
        "available": True,
        "code": detail.get("code") if detail else (code or None),
        "date": date_text,
        "model": cfg["model"],
        "focus": focus,
        "content": content,
        "note": "模型输出仅供参考；数据为历史经验频率，非预测，不构成投资建议。",
    }
