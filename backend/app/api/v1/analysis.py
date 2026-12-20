"""分析接口：从本地日线衍生涨停/连板与板块龙头数据。

所有数据来自本地已拉取的真实日线，不是实时行情，也不是模拟数据。
行业分类缓存需用已保存的 Token 刷新一次（stock_basic 普通积分可用）。
"""

from datetime import date, timedelta
from functools import lru_cache

from fastapi import APIRouter, HTTPException

from data.service import DataService

from ...core.analysis import limit_pools, market, sentiment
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
