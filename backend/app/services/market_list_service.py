"""市场股票全量列表：每次访问实时从 Tushare stock_basic 拉取，不缓存。

需求：数据每次访问都重新拉；可按行业筛选、按代码/名称搜索。
拉不到（无 token / 无权 / 限频 / 空数据）必须明确报错，不用旧缓存或假数据冒充。
"""

from __future__ import annotations

from . import token_store

# stock_basic 拉全量在册股票的基础字段；list_status=L 只取上市状态。
_FIELDS = "ts_code,name,area,industry,list_date,list_status"


def _stringify(value) -> str:
    """Tushare / pandas 返回值统一成字符串，NaN 归空。"""
    if value is None:
        return ""
    text = str(value).strip()
    return "" if text.lower() in ("nan", "none", "nat") else text


def fetch_stocks(industry: str = "", keyword: str = "") -> dict:
    """实时拉取全部 A 股列表，返回 (总数, 行业清单, 筛选后的股票列表)。

    industry: 行业精确匹配（"全部" 或空表示不筛选）。
    keyword: 代码或名称的包含匹配（不区分大小写）。数字/名称都可搜。
    """
    import tushare as ts

    token = token_store.load_token()
    if not token:
        raise ValueError("尚未保存 Tushare Token，请在设置页填写后再访问市场列表")

    ts.set_token(token.strip())
    pro = ts.pro_api()
    df = pro.stock_basic(exchange="", list_status="L", fields=_FIELDS)
    if df is None or df.empty:
        raise RuntimeError("股票列表拉取为空，请检查 token 权限或接口限频")

    records = df.to_dict("records")
    # 行业选项：全量去重后按名称排序，供前端下拉；带"全部"由前端自己加
    industries = sorted({
        _stringify(r.get("industry")) for r in records
        if _stringify(r.get("industry"))
    })

    want_industry = (industry or "").strip()
    if want_industry in ("全部", "all"):
        want_industry = ""
    kw = (keyword or "").strip().lower()

    stocks: list[dict] = []
    for r in records:
        name = _stringify(r.get("name"))
        code = _stringify(r.get("ts_code"))
        ind = _stringify(r.get("industry"))
        if want_industry and ind != want_industry:
            continue
        if kw and kw not in code.lower() and kw not in name.lower():
            continue
        stocks.append({
            "ts_code": code,
            "name": name,
            "industry": ind,
            "area": _stringify(r.get("area")),
            "list_date": _stringify(r.get("list_date")),
        })

    # 默认按代码升序，列表稳定；前端再自行排序也不影响。
    stocks.sort(key=lambda x: x["ts_code"])
    return {
        "total": len(records),
        "industries": industries,
        "count": len(stocks),
        "stocks": stocks,
        "source": "Tushare stock_basic（实时拉取，未使用缓存）",
    }
