#!/usr/bin/env bash
# Sentinel 服务重启脚本：停止上次残留服务 → 启动本次服务（固定端口 8002）。
# 用法：在任意目录执行 /Users/dddd/Work/Sentinel/restart.sh

set -u
PORT=8002
ROOT="$(cd "$(dirname "$0")" && pwd)"
LOG="$ROOT/server.log"
UVICORN="$ROOT/.venv/bin/uvicorn"

cd "$ROOT" || exit 1

# 找占用端口的进程 + 本项目的 uvicorn 进程（只匹配本项目，不误杀其他服务）
find_pids() {
  local pids cmd_pids
  pids="$(lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || true)"
  cmd_pids="$(pgrep -f "uvicorn backend.app.main:app" 2>/dev/null || true)"
  printf '%s\n%s\n' "$pids" "$cmd_pids" | grep -E '^[0-9]+$' | sort -u | tr '\n' ' '
}

port_listener() {
  lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | tr '\n' ' '
}

# 1. 停止上次残留服务
stop_old() {
  local all
  all="$(find_pids)"
  if [ -z "$(echo "$all" | tr -d ' ')" ]; then
    echo "没有发现上次残留的服务。"
    return 0
  fi

  echo "发现上次服务进程：${all}，正在停止…"
  # shellcheck disable=SC2086
  kill $all 2>/dev/null || true
  sleep 1

  local left
  left="$(for p in $all; do kill -0 "$p" 2>/dev/null && echo "$p"; done | tr '\n' ' ')"
  if [ -n "$(echo "$left" | tr -d ' ')" ]; then
    echo "仍有进程未退出，强制停止：${left}"
    # shellcheck disable=SC2086
    kill -9 $left 2>/dev/null || true
    sleep 1
  fi

  # 确认端口已释放，否则绝不继续（避免带着旧服务启动、误报成功）
  local listener
  listener="$(port_listener)"
  if [ -n "$(echo "$listener" | tr -d ' ')" ]; then
    echo "错误：端口 ${PORT} 仍被进程 ${listener} 占用，已中止启动。" >&2
    echo "请手动处理：kill -9 ${listener}" >&2
    exit 1
  fi
  echo "旧服务已停止，端口已释放。"
}

# 2. 启动本次服务
start_new() {
  if [ ! -x "$UVICORN" ]; then
    echo "错误：找不到 ${UVICORN}，请先创建虚拟环境并安装依赖。" >&2
    exit 1
  fi
  echo "正在启动服务（端口 ${PORT}，独立后台进程）…"
  # macOS 没有 setsid 命令，用 Python 的 os.setsid() 开新会话：
  # 服务脱离当前终端的进程组与会话，关掉终端也不会被 SIGHUP 带走。
  # stdin 重定向到 /dev/null，避免后台进程读终端输入而挂起。
  nohup "$ROOT/.venv/bin/python" -c \
    'import os, sys; os.setsid(); os.execv(sys.argv[1], sys.argv[1:])' \
    "$UVICORN" backend.app.main:app --port "$PORT" \
    </dev/null >> "$LOG" 2>&1 &
  local new_pid=$!

  # 等待健康检查确认真正起来（最多 15 秒）
  for _ in $(seq 1 30); do
    if curl -s -m 1 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
      local listener
      listener="$(port_listener)"
      echo "启动成功：http://localhost:$PORT （接口文档 /docs）"
      echo "本次服务进程：${new_pid}，监听进程：${listener}，日志：${LOG}"
      return 0
    fi
    # 进程提前退出则打印日志并失败
    if ! kill -0 "$new_pid" 2>/dev/null; then
      echo "启动失败，进程已退出。日志内容：" >&2
      cat "$LOG" >&2
      exit 1
    fi
    sleep 0.5
  done
  echo "启动超时（15 秒），请查看日志：${LOG}" >&2
  exit 1
}

stop_old
start_new
