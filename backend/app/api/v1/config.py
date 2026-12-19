"""本机配置接口：Token 的读取与保存。

Token 只保存在运行服务的这台电脑上，不进 git、不上传外部服务。
前端从接口读取，避免 localStorage 按浏览器/端口隔离导致"换了地址就没了"。
"""

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from ...services.token_store import clear_token, load_token, save_token

router = APIRouter(tags=["config"])


class TokenPayload(BaseModel):
    token: str


@router.get("/config/token")
def get_token():
    return {"token": load_token()}


@router.put("/config/token")
def put_token(payload: TokenPayload):
    try:
        save_token(payload.token)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    return {"ok": True}


@router.delete("/config/token")
def delete_token():
    clear_token()
    return {"ok": True}
