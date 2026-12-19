"""策略参数接口：供界面渲染五阶段参数表。

返回每个字段的默认值和大白话说明，用户只改数字、只看结论。
"""

from fastapi import APIRouter

from ...core.strategy.params import StrategyParams

router = APIRouter(prefix="/strategy", tags=["策略"])

# 阶段中文名（大白话）
STAGE_NAMES = {
    "trend": "一、大方向",
    "volume": "二、有没有人买",
    "position": "三、位置划不划算",
    "price": "四、买卖价位",
    "risk": "五、风控",
    "universe": "六、股票池与市场过滤",
}


def _describe_model(model) -> list[dict]:
    """把一个参数分组转成界面可渲染的字段列表。"""
    fields = []
    for name, field in model.model_fields.items():
        extra = field.json_schema_extra or {}
        default = field.default
        fields.append({
            "key": name,
            "label": extra.get("help", name),  # 大白话说明直接当标签
            "value": default,
            "type": "bool" if isinstance(default, bool) else ("int" if isinstance(default, int) else "float"),
        })
    return fields


@router.get("/params")
def get_params():
    """返回五阶段参数表：默认值 + 大白话说明。"""
    defaults = StrategyParams()
    groups = []
    for stage_key, stage_name in STAGE_NAMES.items():
        model = getattr(defaults, stage_key)
        groups.append({
            "key": stage_key,
            "name": stage_name,
            "fields": _describe_model(type(model)),
        })
    return {"groups": groups}
