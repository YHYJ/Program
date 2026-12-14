#!/usr/bin/env bash

: <<!
Name: install-tailscale.sh
Author: YJ
Email: yj1516268@outlook.com
Created Time: 2026-12-13 15:58:01

Description: Tailscale 客户端一键安装脚本

Attentions:
- 自动开启接受子网路由和 DNS 设置

Depends:
-
!

set -euo pipefail

# ---------- 颜色 ----------
if [[ -t 1 ]]; then
  RED=$'\e[31m'
  GRN=$'\e[32m'
  YEL=$'\e[33m'
  BLU=$'\e[34m'
  BLD=$'\e[1m'
  RST=$'\e[0m'
else
  RED=''
  GRN=''
  YEL=''
  BLU=''
  BLD=''
  RST=''
fi
info() { printf '%s[*]%s %s\n' "$BLU" "$RST" "$*"; }
ok() { printf '%s[+]%s %s\n' "$GRN" "$RST" "$*"; }
warn() { printf '%s[!]%s %s\n' "$YEL" "$RST" "$*"; }
err() { printf '%s[x]%s %s\n' "$RED" "$RST" "$*" >&2; }
hr() { printf '%s\n' "------------------------------------------------------------"; }

# ---------- 基础检查 ----------
if [[ $EUID -ne 0 ]]; then
  err "请以 root 或 sudo 运行此脚本。"
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  err "未找到 curl 命令，请先安装 curl（例如：sudo apt install curl / sudo pacman -S curl）。"
  exit 1
fi

echo
echo "${BLD}========== Tailscale Linux 客户端安装向导 ==========${RST}"
echo "本脚本将安装客户端并开启‘接受子网路由’与‘接受 DNS’。"
echo "不会修改 IP 转发，也不会宣告任何网段。"
hr

# ---------- 1. 安装 Tailscale ----------
echo
if command -v tailscale >/dev/null 2>&1; then
  ok "Tailscale 已安装，跳过安装步骤：$(tailscale version | head -n1)"
else
  info "使用官方脚本安装 Tailscale..."
  # 官方脚本会自动识别 Debian/Ubuntu/Arch/Fedora 等常见发行版
  curl -fsSL https://tailscale.com/install.sh | sh
  ok "安装完成。"
fi

# ---------- 2. 启动服务 ----------
if command -v systemctl >/dev/null 2>&1; then
  info "确保 tailscaled 服务已启动并开机自启..."
  systemctl enable --now tailscaled 2>/dev/null || true
else
  warn "未检测到 systemd，请确保 tailscaled 守护进程已在后台运行。"
fi

# ---------- 3. 登录并配置核心参数 ----------
echo
info "正在启动 Tailscale 客户端..."
echo "如果终端打印了 URL，请在浏览器中打开并完成认证登录。"
hr

# Linux 客户端必须显式接受子网路由，否则无法访问其他节点后方的设备
# 默认会自动接受 DNS 设置（用于 MagicDNS 或 Split DNS）
tailscale up --accept-routes --accept-dns=true

# ---------- 4. 结果输出 ----------
TS_IP="$(tailscale ip -4 2>/dev/null | head -n1 || true)"

echo
echo "${BLD}============================================================${RST}"
echo "${GRN}${BLD}✅ 客户端配置完成${RST}"
echo "${BLD}============================================================${RST}"
if [[ -n "$TS_IP" ]]; then
  echo "本机 Tailscale IP：${BLD}${TS_IP}${RST}"
fi
echo "已开启：接受子网路由 (--accept-routes) / 接受 DNS (--accept-dns)"
echo

echo "${BLD}【状态检查与验证】${RST}"
hr
printf '%s\n' \
  "• 查看网络内其他设备状态：" \
  "    tailscale status" \
  "" \
  "• 验证是否能通过子网路由访问远端局域网设备：" \
  "    ping <远端设备的局域网IP>" \
  "    ssh user@<远端设备的局域网IP>" \
  "" \
  "• 验证子网路由是否已成功注入本地路由表：" \
  "    ip route | grep '100.64.0.0/10'     # Tailscale 虚拟网段" \
  "    ip route | grep '<远端局域网网段>'   # 例如 192.168.1.0/24" \
  "" \
  "• 如需修改主机名（在 Tailscale 列表中显示的名称）：" \
  "    sudo tailscale set --hostname=<新名称>"
echo
echo "${GRN}现在你可以像在同一个局域网内一样访问其他设备了。${RST}"
