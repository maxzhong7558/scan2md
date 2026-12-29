#!/bin/bash
set -uo pipefail
GREEN='\033[0;32m'; BLUE='\033[0;34m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; NC='\033[0m'

# 定位脚本所在目录（保证无论从哪里调用都能找到同目录的模板）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_TEMPLATE="$SCRIPT_DIR/scan2md.conf.example"
CONF_DEST="${SCAN2MD_CONF:-$HOME/.config/scan2md.conf}"

echo -e "${BLUE}══════ scan2md 安装向导 ══════${NC}"

# ---------- 1. 系统检测 ----------
OS="$(uname -s)"
echo -e "🖥️  系统     : $OS"

# ---------- 2. 依赖安装 ----------
install_macos() {
    if ! command -v brew >/dev/null 2>&1; then
        echo -e "${YELLOW}⚠️  未检测到 Homebrew，正在安装...${NC}"
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || {
            echo -e "${RED}❌ Homebrew 安装失败，请手动安装后重试${NC}"
            exit 1
        }
    fi
    echo -e "🍺 正在安装依赖: poppler uv ..."
    brew install poppler uv || {
        echo -e "${RED}❌ brew install 失败${NC}"
        exit 1
    }
}

case "$OS" in
    Darwin)
        install_macos
        ;;
    Linux)
        echo -e "${YELLOW}⚠️  Linux 请手动安装依赖：${NC}"
        echo -e "     poppler (提供 pdftoppm):  sudo apt install poppler-utils   # Debian/Ubuntu"
        echo -e "     uv:                       curl -LsSf https://astral.sh/uv/install.sh | sh"
        ;;
    *)
        echo -e "${RED}❌ 不支持的系统: $OS${NC}"
        exit 1
        ;;
esac

# ---------- 3. 复制配置 ----------
CONF_DIR="$(dirname "$CONF_DEST")"
mkdir -p "$CONF_DIR"

if [ -f "$CONF_DEST" ]; then
    echo -e "${YELLOW}⏭️  配置文件已存在，跳过复制: $CONF_DEST${NC}"
else
    if [ -f "$CONF_TEMPLATE" ]; then
        cp "$CONF_TEMPLATE" "$CONF_DEST"
        echo -e "${GREEN}✅ 已创建配置: $CONF_DEST${NC}"
    else
        echo -e "${RED}❌ 找不到模板文件: $CONF_TEMPLATE${NC}"
        exit 1
    fi
fi

# ---------- 4. 赋予可执行权限 ----------
chmod +x "$SCRIPT_DIR/scan2md.sh" "$SCRIPT_DIR/scan2md_batch.sh"
echo -e "${GREEN}✅ 已赋予脚本可执行权限${NC}"

# ---------- 5. 校验 ----------
echo -e "\n${BLUE}────────── 校验 ──────────${NC}"
MISSING=0
for cmd in pdftoppm uv; do
    if command -v "$cmd" >/dev/null 2>&1; then
        echo -e "   ${GREEN}✓${NC} $cmd"
    else
        echo -e "   ${RED}✗${NC} $cmd 未找到"
        MISSING=1
    fi
done

echo
if [ "$MISSING" = "1" ]; then
    echo -e "${RED}⚠️  仍有依赖缺失，请安装后重试${NC}"
    exit 1
fi

echo -e "${GREEN}✅ 安装完成！${NC}"
echo -e "   下一步：编辑 $CONF_DEST 填入你的 API 地址 / 模型 / 密钥"
echo -e "   用法示例："
echo -e "     ./scan2md.sh ~/Documents/scans/report.pdf"
echo -e "     ./scan2md_batch.sh -r ~/Documents/scans"
