"""大模型连接的本机持久化配置。

保存在数据目录的 llm_config.json（默认 ~/vigil-data/llm_config.json），权限 600。
只存连接信息，不进 git；前端从接口读取，避免 localStorage 按端口隔离。
"""

import json
import os
from pathlib import Path

from data.paths import data_dir

LLM_FILE = "llm_config.json"


def config_path() -> Path:
    return data_dir() / LLM_FILE


def load_config() -> dict:
    """读取配置；未配置时返回空串。"""
    path = config_path()
    if not path.exists():
        return {"base_url": "", "api_key": "", "model": ""}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {"base_url": "", "api_key": "", "model": ""}
    return {
        "base_url": str(data.get("base_url") or "").strip(),
        "api_key": str(data.get("api_key") or "").strip(),
        "model": str(data.get("model") or "").strip(),
    }


def save_config(base_url: str, model: str, api_key: str = "") -> dict:
    """保存配置。api_key 传空串表示保留原密钥（前端不回传密钥明文）。"""
    url = (base_url or "").strip().rstrip("/")
    name = (model or "").strip()
    if not url.startswith(("http://", "https://")):
        raise ValueError("API 地址需以 http:// 或 https:// 开头")
    if not name:
        raise ValueError("模型名不能为空")
    old = load_config()
    value = {
        "base_url": url,
        "model": name,
        "api_key": (api_key or "").strip() or old["api_key"],
    }
    path = config_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(value, f, ensure_ascii=False, indent=2)
    except Exception:
        if tmp.exists():
            tmp.unlink()
        raise
    os.chmod(str(tmp), 0o600)
    os.replace(str(tmp), str(path))
    os.chmod(str(path), 0o600)
    return value


def clear_config() -> None:
    path = config_path()
    if path.exists():
        path.unlink()


def chat_endpoint(base_url: str) -> str:
    """把用户填写的 OpenAI 兼容地址补全成 /chat/completions 完整地址。

    智谱 /api/paas/v4、Kimi /v1、百炼 /compatible-mode/v1 等已带版本号的
    地址不能再补 /v1；只给裸域名补 /v1。
    """
    base = (base_url or "").rstrip("/")
    if base.endswith("/chat/completions"):
        return base
    last = base.rsplit("/", 1)[-1].lower()
    if last.startswith("v") and last[1:].isdigit():
        return base + "/chat/completions"
    return base + "/v1/chat/completions"


def public_config() -> dict:
    """给前端的脱敏视图：不返回密钥明文。"""
    cfg = load_config()
    return {
        "base_url": cfg["base_url"],
        "model": cfg["model"],
        "api_key_set": bool(cfg["api_key"]),
        "configured": bool(cfg["base_url"] and cfg["model"]),
    }
