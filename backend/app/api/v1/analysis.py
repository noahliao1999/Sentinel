"""分析接口：从本地日线衍生涨停/连板与板块龙头数据。

所有数据来自本地已拉取的真实日线，不是实时行情，也不是模拟数据。
行业分类缓存需用已保存的 Token 刷新一次（stock_basic 普通积分可用）。
"""

from datetime import date, timedelta
from functools import lru_cache

from fastapi import APIRouter, HTTPException

from data.service import DataService

from ...core.analysis import (
    limit_pools, limitup_playbook, limitup_track, market, market_macro,
    market_temperature, playbook_review, sentiment,
)
from ...services import news_service
from ...services.token_store import load_token

router = APIRouter(prefix="/analysis", tags=["分析"])


def _latest_data_day() -> date | None:
    """本地最近一个有数据的交易日；无数据返回 None。"""
    days = market.available_trading_days()
    return date.fromisoformat(days[-1]) if days else None


@router.get("/market/leaders")
def market_leaders(day: date | None = None, limit: int = 40):
    """某日板块龙头（按行业聚合，取行业内涨幅居前个股）。默认最近数据日。"""
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    try:
        return market.leaders_list(target, limit=limit)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"计算板块龙头失败：{e}")


@router.get("/market/limitup")
def market_limitup(day: date | None = None, limit: int = 60):
    """某日涨停/连板列表。默认最近数据日。"""
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    try:
        return market.limitup_list(target, limit=limit)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"计算涨停列表失败：{e}")


@router.get("/market/days")
def market_days():
    """返回本地已有的交易日列表（供前端选择日期）。"""
    days = market.available_trading_days()
    return {"days": days, "latest": days[-1] if days else None}


@router.post("/market/refresh-industry")
def refresh_industry():
    """用已保存的 Token 刷新行业分类缓存。"""
    try:
        count = market.refresh_industry(load_token())
    except (ValueError, RuntimeError) as e:
        raise HTTPException(status_code=400, detail=str(e))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"刷新行业分类失败：{e}")
    return {"ok": True, "count": count}


@router.get("/market/industry-status")
def industry_status():
    """查询行业分类缓存状态。"""
    from data.paths import data_dir
    path = data_dir() / market.INDUSTRY_FILE
    return {"ready": path.exists(), "file": str(path)}


@lru_cache(maxsize=16)
def _sentiment_cached(day_iso: str, recent: int, ma_window: int) -> dict:
    """情绪指标按 (日期, 参数) 缓存；数据拉取后重启服务或换日期即刷新。

    涨停/跌停/炸板/连板家数直接复用打板四池的同一份数据（东财榜单优先），
    避免同页出现「情绪面板 64 家、打板池 50 家」两套互相矛盾的口径。
    宽度/溢价/等权指数/择时状态仍由本地全市场日线计算。
    """
    target = date.fromisoformat(day_iso)
    svc = DataService()
    frame = svc.daily(target - timedelta(days=420), target)
    out = sentiment.compute(frame, target, names=svc.names(),
                            recent=recent, ma_window=ma_window)
    try:
        pools = limit_pools.pools(target)
        sm = pools["summary"]
        out.update({
            "limit_up": sm["limit_up"] + sm["broken_up"],
            "sealed_up": sm["limit_up"],
            "broken": sm["broken_up"],
            "broken_rate": round(100.0 - sm["up_sealed_rate"], 1),
            "limit_down": sm["limit_down"] + sm["broken_down"],
            "sealed_down": sm["limit_down"],
            "max_board": sm["max_board"],
            "board_dist": dict(sm["board_dist"]),
            "pool_source": pools["source"],
            "pool_note": pools["note"],
        })
        # recent 序列最后一天同步为同一口径，避免历史行与当日打架
        if out["recent"] and out["recent"][-1]["day"] == day_iso:
            out["recent"][-1].update({
                "limit_up": out["limit_up"], "sealed_up": out["sealed_up"],
                "broken": out["broken"], "broken_rate": out["broken_rate"],
                "limit_down": out["limit_down"],
            })
        out["note"] = ("涨停/跌停/炸板/连板家数与打板四池同源（"
                       + ("东方财富盘后榜单" if pools["source"] == "eastmoney" else "本地日线近似")
                       + "）；宽度/昨涨停溢价/等权指数/择时由本地全市场日线计算，非实时行情。")
    except Exception:
        pass  # 打板池失败时保留情绪面板自身的本地口径
    return out


@router.get("/market/sentiment")
def market_sentiment(day: date | None = None, recent: int = 10, ma_window: int = 20):
    """市场情绪周期：涨停/跌停/炸板率/昨日涨停溢价/连板梯队/宽度/择时状态。

    全部基于本地收盘后日线静态计算，非实时行情。默认最近数据日。
    """
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    recent = max(1, min(int(recent), 60))
    if ma_window < 2 or ma_window > 120:
        raise HTTPException(status_code=400, detail="均线周期需在 2~120 之间")
    try:
        return _sentiment_cached(target.isoformat(), recent, ma_window)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"计算市场情绪失败：{exc}")


@router.get("/market/quotes")
def market_quotes(codes: str = "", day: date | None = None):
    """按本地日线最新收盘价给持仓估值：codes 用逗号分隔，如 000001.SZ,600000.SH。"""
    wanted = [c.strip() for c in codes.split(",") if c.strip()]
    if not wanted:
        raise HTTPException(status_code=400, detail="codes 不能为空")
    if len(wanted) > 200:
        raise HTTPException(status_code=400, detail="一次最多查询 200 只股票")
    try:
        return market.latest_quotes(wanted, day)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"读取行情失败：{exc}")


@router.get("/market/watch")
def market_watch(codes: str = "", day: date | None = None):
    """自选/持仓盘后体检：收盘、MA20 偏离、20 日回撤、5 日涨幅、涨跌停状态（本地日线）。"""
    wanted = [c.strip() for c in codes.split(",") if c.strip()]
    if not wanted:
        raise HTTPException(status_code=400, detail="codes 不能为空")
    if len(wanted) > 200:
        raise HTTPException(status_code=400, detail="一次最多查询 200 只股票")
    try:
        return market.watch_quotes(wanted, day)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"读取行情失败：{exc}")


def _pool_override(sm: dict | None) -> dict | None:
    """从情绪面板（已并入打板四池同源口径）提取目标日覆盖项；字段不全返回 None。"""
    if not sm:
        return None
    keys = ("limit_up", "sealed_up", "broken", "limit_down", "max_board")
    if not all(sm.get(k) is not None for k in keys):
        return None
    return {k: sm[k] for k in keys}


@router.get("/market/temperature")
def market_temperature_snapshot(day: date | None = None, history: int = 20):
    """市场温度：0-100 八维度加权刻度 + 四档定性 + 最近 history 个交易日序列。

    本地真实日线 + 东财历史指数/资金流；当日涨跌停/连板与打板四池同源，
    历史日按本地日线近似；严格按目标日及之前数据计算，不含未来信息。
    """
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    hist = max(5, min(int(history), 40))
    override = None
    try:
        override = _pool_override(_sentiment_cached(target.isoformat(), 10, 20))
    except Exception:
        override = None
    return market_temperature.snapshot(target.isoformat(), history=hist,
                                       today_override=override)


@router.get("/market/macro")
def market_macro_snapshot(day: date | None = None, news: bool = True):
    """大盘情绪快照：市场温度、指数与量能、资金流向、情绪结构、消息与政策、海外与美联储。

    指数/资金流按目标日真实历史接口取数；情绪结构复用本地打板池同源口径；
    消息面抓公开资讯（news=false 可关闭以加速）。单项失败只降级该项，不编造数值。
    """
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    day_iso = target.isoformat()
    try:
        out = market_macro.macro_snapshot(day_iso)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"计算大盘宏观数据失败：{exc}")

    # 情绪结构：复用与打板页同源的情绪面板（涨停/跌停/炸板/连板/宽度/溢价/择时）
    sm_snapshot = None
    try:
        sm = _sentiment_cached(day_iso, 10, 20)
        sm_snapshot = sm
        out["emotion"] = {
            "available": True,
            "涨停家数": sm.get("limit_up"), "跌停家数": sm.get("limit_down"),
            "封板家数": sm.get("sealed_up"), "炸板数": sm.get("broken"),
            "炸板率%": sm.get("broken_rate"), "连板高度": sm.get("max_board"),
            "上涨家数": sm.get("up"), "下跌家数": sm.get("down"),
            "市场宽度%": sm.get("breadth_pct"),
            "昨日涨停溢价%": sm.get("premium_pct"),
            "择时状态": sm.get("regime"), "regime_note": sm.get("regime_note"),
            "source": sm.get("source", "local_daily"),
        }
    except Exception as exc:
        out["emotion"] = {"available": False, "note": f"情绪结构计算失败：{type(exc).__name__}"}

    # 市场温度：八维度加权刻度，目标日与情绪结构/打板四池同源
    try:
        out["temperature"] = market_temperature.snapshot(
            day_iso, history=20, today_override=_pool_override(sm_snapshot))
    except Exception as exc:
        out["temperature"] = {"available": False,
                              "note": f"市场温度计算失败：{type(exc).__name__}",
                              "dimensions": [], "history": []}

    # 消息与政策 + 海外与美联储
    out["news"] = (news_service.macro_news(day_iso) if news else
                   {"available": False, "items": [], "note": "本次未请求消息面"})
    out["fed_news"] = (news_service.fed_news(day_iso) if news else
                       {"available": False, "items": [], "latest_event": None,
                        "note": "本次未请求消息面"})
    if not out.get("overseas"):
        out["overseas"] = {"available": False, "indices": [], "treasury": {"available": False},
                           "note": "未返回海外数据"}
    out["dimensions"] = {
        "市场温度": out["temperature"].get("available", False),
        "指数与量能": out["indices"]["available"],
        "资金流向": out["funds"]["available"],
        "情绪结构": out["emotion"]["available"],
        "消息与政策": out["news"]["available"],
        "海外与美联储": out["overseas"]["available"],
    }
    return out


@router.get("/market/limitpools")
def market_limitpools(day: date | None = None, refresh: bool = False):
    """打板四池：涨停板 / 涨停炸板 / 跌停板 / 跌停炸板 + 封板率/一字板/回封/连板占比。

    近期交易日优先取东方财富盘后榜单（含连板数、开板/回封次数、封板时间、封单额），
    历史日期或网络失败退回本地日线近似；refresh=true 强制重新抓取。默认最近数据日。
    """
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    try:
        return limit_pools.pools(target, refresh=refresh)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"读取打板池失败：{exc}")

@lru_cache(maxsize=8)
def _limitup_track_cached(day_iso: str, history: int) -> dict:
    return limitup_track.track(date.fromisoformat(day_iso), history=history)


@router.get("/market/limitup-track")
def market_limitup_track(day: date | None = None, history: int = 10, refresh: bool = False):
    """昨日涨停今日追踪：上一交易日涨停板在目标交易日的整体表现与个股明细。

    昨日名单取打板四池涨停板（东财优先，取不到用本地日线近似）；今日表现按目标日
    本地收盘后日线计算（晋级/炸板/跌停/红绿盘/停牌）；附最近 history 个交易日序列。
    """
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    hist = max(3, min(int(history), 30))
    try:
        if refresh:
            return limitup_track.track(target, history=hist, refresh=True)
        return _limitup_track_cached(target.isoformat(), hist)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"计算昨日涨停追踪失败：{exc}")


@lru_cache(maxsize=8)
def _limitup_playbook_cached(day_iso: str) -> dict:
    return limitup_playbook.playbook(date.fromisoformat(day_iso))


@router.get("/market/limitup-playbook")
def market_limitup_playbook(day: date | None = None, code: str | None = None,
                            refresh: bool = False):
    """明日打板预演计划：所选交易日涨停板在下一交易日的条件化操作预案。

    每只涨停股给出定位/优先级、竞价观察点（高开阈值/竞价金额参考/板块联动/同梯队/
    封板质量）、强中弱三档情景（持仓与空仓动作、仓位）、关键价位与风控提示；
    并附市场环境（温度/封板率/昨日涨停溢价/梯队晋级率/仓位建议）。
    传 code 时只返回该股计划（plan 字段）；全部基于目标日及之前数据，非实时行情。
    """
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    try:
        if refresh:
            out = limitup_playbook.playbook(target, refresh=True)
        else:
            out = _limitup_playbook_cached(target.isoformat())
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"计算明日预演计划失败：{exc}")
    if code:
        wanted = code.strip().split(".")[0]
        hit = next((p for p in out.get("plans") or []
                    if str(p.get("code")) == wanted), None)
        out = dict(out)
        out["plans"] = [hit] if hit else []
        out["plan"] = hit
        if hit is None and out.get("available"):
            out["note"] = (f"{code} 不在 {out.get('date')} 涨停板池中，无法生成打板预演计划；"
                           + str(out.get("note") or ""))
    return out


@lru_cache(maxsize=8)
def _limitup_review_cached(day_iso: str, window: int) -> dict:
    return playbook_review.review(date.fromisoformat(day_iso), window=window)


@router.get("/market/limitup-review")
def market_limitup_review(day: date | None = None, window: int = 20,
                          refresh: bool = False):
    """预演规则验证：回看最近 window 个交易日，检验预演标签在次日的真实表现。

    对验证区间每个交易日的涨停股，按「明日预演计划」同一套规则给出优先级
    （重点/观察/回避）、定位、封板强度、连板梯队与市场温度标签，再看它们下一交易日
    的真实涨幅、收红、晋级（再封板）、炸板、跌停与大跌比例；返回总体、分维度分组
    胜率表、逐日序列与重点/回避区分度结论。首次计算约十几秒，之后命中缓存。
    """
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    win = max(5, min(int(window), 40))
    try:
        if refresh:
            return playbook_review.review(target, window=win)
        return _limitup_review_cached(target.isoformat(), win)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"计算预演规则验证失败：{exc}")
