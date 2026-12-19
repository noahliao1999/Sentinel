"""策略参数模型单元测试。"""

import pytest
from pydantic import ValidationError

from backend.app.core.strategy.params import StrategyParams


def test_defaults_match_spec():
    p = StrategyParams()
    assert p.trend.long_term_up is True
    assert p.trend.above_ma is True
    assert p.trend.max_deviation_pct == 8.0
    assert p.trend.ma_window == 20
    assert p.volume.min_volume_ratio == 1.3
    assert p.volume.turnover_min_pct == 3.0
    assert p.volume.turnover_max_pct == 15.0
    assert p.position.min_drawdown_pct == 35.0
    assert p.position.drawdown_window == 0
    assert p.position.max_recent_gain_pct == 20.0
    assert p.position.gain_window == 20
    assert p.price.resistance_window == 20
    assert p.price.support_window == 20
    assert p.price.exit_on_support_break is False
    assert p.risk.take_profit_pct == 12.0
    assert p.risk.stop_loss_pct == 5.0
    assert p.risk.max_hold_days == 10
    assert p.risk.max_open_positions == 1
    assert p.risk.position_size_pct == 100.0
    assert p.risk.trailing_stop_pct == 0.0
    assert p.risk.min_days_between_entries == 10
    assert p.risk.cooldown_days_after_loss == 20
    assert p.risk.account_stop_pct == 10.0


def test_help_text_available():
    # 逐项检查每项参数都带大白话 help
    from backend.app.core.strategy.params import (
        PositionParams, PriceParams, RiskParams, TrendParams, VolumeParams,
    )
    for model in (TrendParams, VolumeParams, PositionParams, PriceParams, RiskParams):
        for name, field in model.model_fields.items():
            extra = field.json_schema_extra or {}
            assert extra.get("help"), f"{model.__name__}.{name} 缺少大白话说明"


def test_boundary_validation():
    from backend.app.core.strategy.params import RiskParams
    with pytest.raises(ValidationError):
        RiskParams(stop_loss_pct=0)
    with pytest.raises(ValidationError):
        RiskParams(take_profit_pct=-1)


def test_new_param_validation():
    from backend.app.core.strategy.params import RiskParams, TrendParams
    with pytest.raises(ValidationError):
        TrendParams(ma_window=1)
    with pytest.raises(ValidationError):
        RiskParams(position_size_pct=0)
    with pytest.raises(ValidationError):
        RiskParams(position_size_pct=101)
    with pytest.raises(ValidationError):
        RiskParams(trailing_stop_pct=-1)


def test_position_and_price_new_param_validation():
    from backend.app.core.strategy.params import PositionParams
    with pytest.raises(ValidationError):
        PositionParams(gain_window=1)
    with pytest.raises(ValidationError):
        PositionParams(drawdown_window=-1)
