#!/usr/bin/env bash

: <<!
Name: install-tailscale-setup-router.sh
Author: YJ
Email: yj1516268@outlook.com
Created Time: 2020-04-27 11:10:22

Description: Tailscale 子网路由器交互式一键配置脚本

Attentions: 适用于
- Arch Linux
- Raspberry Pi OS
- Armbian
- 以及大多数基于 Debian/Ubuntu 的发行版

Depends:
- git
- make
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

echo
echo "${BLD}========== Tailscale 子网路由器配置向导 ==========${RST}"
echo "本脚本会把${BLD}本机所在的局域网${RST}宣告进 Tailnet，"
echo "使 Tailnet 中其他地点的设备能够访问该局域网内的所有设备与端口。"
echo
echo "本脚本将完成："
echo "  1. 安装 Tailscale（按发行版自动选择）"
echo "  2. 开启内核 IP 转发（子网路由器必需）"
echo "  3. 使用 Auth Key 认证并宣告本机所在局域网网段"
echo "  4. 打印后续各类型设备的接入说明"
hr
echo

# ---------- 显示本机网络供参考 ----------
info "本机当前 IPv4 地址（用于判断应宣告哪个网段）："
if ip -o -f inet addr show 2>/dev/null | grep -q .; then
  ip -o -f inet addr show | awk '{printf "    %-10s %s\n", $2, $4}'
else
  warn "无法读取网卡信息，请手动确认本机所在局域网网段。"
fi
echo
info "提示：通常应填写与上述地址同网段的网络地址，"
echo "      例如本机地址为 192.168.1.23/24，则网段为 192.168.1.0/24。"
echo

# ---------- 交互输入：网段 ----------
while true; do
  read -rp "请输入${BLD}本机所在局域网${RST}的网段（CIDR）: " SUBNET || {
    err "输入被中断。"
    exit 1
  }
  if [[ "$SUBNET" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$ ]]; then
    IFS='/.' read -r o1 o2 o3 o4 p <<<"$SUBNET"
    if ((o1 <= 255 && o2 <= 255 && o3 <= 255 && o4 <= 255 && p <= 32)); then
      break
    fi
  fi
  warn "格式不正确，请重新输入（示例：192.168.1.0/24）。"
done

# ---------- 交互输入：Auth Key ----------
echo
info "请在 Tailscale 管理后台生成 Auth Key："
echo "    https://login.tailscale.com/admin/settings/keys"
echo "    建议选择 Reusable（可复用）类型，便于后续配置其他设备。"
while true; do
  read -rsp "请输入 Auth Key（以 tskey- 开头，输入不回显）: " AUTH_KEY || {
    err "输入被中断。"
    exit 1
  }
  echo
  if [[ "$AUTH_KEY" == tskey-* && ${#AUTH_KEY} -gt 20 ]]; then
    break
  fi
  warn "Auth Key 格式不正确（应以 tskey- 开头且长度足够）。"
done

# ---------- 二次确认 ----------
echo
hr
info "即将执行的操作："
echo "    本机角色：子网路由器"
echo "    宣告网段：${BLD}${SUBNET}${RST}"
echo "    认证方式：Auth Key ${AUTH_KEY:0:12}...${AUTH_KEY: -4}（中间已隐藏）"
hr
read -rp "确认开始？[Y/n] " confirm || true
[[ "${confirm,,}" == "n" ]] && {
  info "已取消。"
  exit 0
}

# ---------- 1. 安装 Tailscale ----------
echo
info "检测发行版并安装 Tailscale..."
. /etc/os-release 2>/dev/null || true
DISTRO_ID="${ID:-unknown}"

install_tailscale() {
  case "$DISTRO_ID" in
  arch | archarm | manjaro | endeavouros)
    info "检测到 Arch 系发行版，使用 pacman 安装..."
    pacman -Sy --needed --noconfirm tailscale
    ;;
  raspbian | debian | ubuntu)
    info "检测到 Debian / Ubuntu / Raspberry Pi OS 系，使用官方安装脚本..."
    curl -fsSL https://tailscale.com/install.sh | sh
    ;;
  *)
    warn "未识别的发行版 ($DISTRO_ID)，尝试官方安装脚本..."
    if ! curl -fsSL https://tailscale.com/install.sh | sh; then
      err "官方脚本失败，可改用 Tailscale 静态二进制：https://tailscale.com/download/linux"
      exit 1
    fi
    ;;
  esac
}

if command -v tailscale >/dev/null 2>&1; then
  ok "Tailscale 已安装，跳过安装：$(tailscale version | head -n1)"
else
  install_tailscale
fi

# ---------- 2. 启用 tailscaled ----------
if command -v systemctl >/dev/null 2>&1; then
  systemctl enable --now tailscaled 2>/dev/null || true
  ok "tailscaled 已启用并尝试启动。"
fi

# ---------- 3. 开启 IP 转发 ----------
echo
info "配置内核 IP 转发..."
SYSCTL_FILE="/etc/sysctl.d/99-tailscale.conf"
touch "$SYSCTL_FILE"

grep -qE '^net\.ipv4\.ip_forward\s*=\s*1' "$SYSCTL_FILE" 2>/dev/null ||
  echo "net.ipv4.ip_forward = 1" >>"$SYSCTL_FILE"

if [[ -f /proc/sys/net/ipv6/conf/all/forwarding ]]; then
  grep -qE '^net\.ipv6\.conf\.all\.forwarding\s*=\s*1' "$SYSCTL_FILE" 2>/dev/null ||
    echo "net.ipv6.conf.all.forwarding = 1" >>"$SYSCTL_FILE"
fi

sysctl -p "$SYSCTL_FILE" >/dev/null

if [[ "$(cat /proc/sys/net/ipv4/ip_forward)" != "1" ]]; then
  err "IP 转发未生效，请检查 $SYSCTL_FILE。"
  exit 1
fi
ok "IP 转发已开启。"

# ---------- 4. 认证并宣告子网路由 ----------
echo
info "启动 Tailscale 并宣告子网路由 $SUBNET ..."
tailscale up \
  --auth-key="$AUTH_KEY" \
  --advertise-routes="$SUBNET" \
  --accept-dns=false \
  --accept-routes=false
ok "Tailscale 已启动。"

# ---------- 5. 后续配置清单 ----------
TAILSCALE_IP="$(tailscale ip -4 2>/dev/null | head -n1 || true)"

echo
echo "${BLD}============================================================${RST}"
echo "${GRN}${BLD}✅ 子网路由器配置完成${RST}"
echo "${BLD}============================================================${RST}"
echo "本机 Tailscale IP：${TAILSCALE_IP:-（无法读取）}"
echo "已宣告网段：${SUBNET}"
echo

echo "${BLD}【必须立即完成的两步】${RST}"
hr
echo "1) 在管理后台批准这条路由（不批准则路由不生效）"
echo "   打开：https://login.tailscale.com/admin/machines"
echo "   找到本机 → 右侧 ... 菜单 → ${BLD}Edit route settings${RST}"
echo "   勾选 ${BLD}${SUBNET}${RST} → Save"
echo
echo "2) 禁用本机密钥过期（防止本机掉线导致子网路由失效）"
echo "   同一设备菜单 → ${BLD}Disable key expiry${RST}"
echo

echo "${BLD}【各类型设备如何接入】${RST}"
hr
printf '%s\n' \
  "• ${BLD}目标子网内的设备${RST}（NAS、服务器、打印机、IoT 等）" \
  "    ${GRN}无需安装任何 Tailscale 软件${RST}。" \
  "    它们通过本机的子网路由被 Tailnet 内其他设备访问。" \
  "" \
  "• ${BLD}Windows / macOS 客户端${RST}" \
  "    从官网下载安装 → 用同一账号登录即可。" \
  "    这两种系统${GRN}默认自动接受子网路由${RST}，无需额外命令。" \
  "    访问方式：直接用目标设备的局域网 IP（如 192.168.1.50:5000）。" \
  "" \
  "• ${BLD}Linux 客户端${RST}（关键差异，必须手动操作）" \
  "    安装后执行：sudo tailscale up" \
  "    完成认证后${YEL}必须${RST}执行：sudo tailscale set --accept-routes" \
  "    否则本机路由表中不会出现 ${SUBNET}，无法访问目标子网内设备。" \
  "    可用 ip route | grep ${SUBNET%/*} 验证路由是否已注入。" \
  "" \
  "• ${BLD}Android / iOS 客户端${RST}" \
  "    从应用商店安装官方客户端 → 登录同一账号即可。" \
  "    官方客户端默认接受子网路由。" \
  "" \
  "• ${BLD}HarmonyOS NEXT / HarmonyOS 5+ 客户端${RST}" \
  "    系统不再兼容 Android 应用，官方 Android 版客户端无法使用。" \
  "    改用社区原生客户端 ${BLD}MeshArc${RST}（华为应用市场搜索或从其 GitHub 获取）。" \
  "    在 App 中完成浏览器登录 → 允许 VPN 授权。" \
  "    建议把 MeshArc 加入电池优化白名单，防止后台掉线。" \
  "    ${YEL}MeshArc 暂不支持 MagicDNS${RST}，访问目标设备必须用${BLD}纯局域网 IP${RST}。" \
  "" \
  "• ${BLD}若还需要访问另一个地点的局域网${RST}" \
  "    在那边再选一台常开设备，重复运行本脚本，" \
  "    网段填该地点局域网网段。" \
  "    ${YEL}务必确保各地点的局域网网段互不重叠${RST}（如 192.168.1.0/24 与 192.168.2.0/24）。" \
  "    网段重叠会导致路由冲突，必须先修改其中一个地点的路由器 LAN 网段。"

echo
echo "${BLD}【验证方法】${RST}"
hr
printf '%s\n' \
  "在${BLD}另一地点${RST}已接受子网路由的设备上执行：" \
  "    ping <目标子网内某设备的局域网IP>" \
  "    ssh 用户名@<目标子网内某Linux设备的局域网IP>" \
  "    curl -I http://<目标子网内某设备的局域网IP>:<端口>" \
  "" \
  "在 Linux 客户端上确认子网路由已生效：" \
  "    ip route | grep ${SUBNET%/*}" \
  "" \
  "在本机（子网路由器）上确认 Tailscale 状态与宣告的路由：" \
  "    tailscale status" \
  "    tailscale debug prefs | grep -i advertise"
echo

echo "${BLD}【本机状态】${RST}"
hr
tailscale status || true
echo
echo "${GRN}全部完成。按上方清单完成剩余操作即可。${RST}"
