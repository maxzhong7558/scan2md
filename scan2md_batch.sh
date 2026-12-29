#!/bin/bash
set -uo pipefail
GREEN='\033[0;32m'; BLUE='\033[0;34m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; NC='\033[0m'

# ---------- 读取配置 ----------
CONF_FILE="${SCAN2MD_CONF:-$HOME/.config/scan2md.conf}"

if [ -f "$CONF_FILE" ]; then
    if ! bash -n "$CONF_FILE" 2>/dev/null; then
        echo -e "${RED}❌ 配置文件存在语法错误: $CONF_FILE${NC}"
        echo -e "${RED}   请检查后重试（可用 'bash -n \"$CONF_FILE\"' 查看详情）${NC}"
        exit 1
    fi
    # shellcheck disable=SC1090
    if ! source "$CONF_FILE"; then
        echo -e "${RED}❌ 配置文件加载失败: $CONF_FILE${NC}"
        exit 1
    fi
    CONF_STATUS="loaded ($CONF_FILE)"
else
    CONF_STATUS="not found, using defaults"
fi

: "${API_BASE:=http://localhost:8000}"
: "${OLLAMA_MODEL:=}"
: "${API_KEY:=}"

export OLLAMA_MODEL
export API_KEY

# ---------- 依赖检查 ----------
for cmd in pdftoppm uv find; do
    command -v "$cmd" >/dev/null || {
        echo -e "${RED}❌ 缺少依赖命令: $cmd${NC}"; exit 1; }
done

# ---------- 用法 ----------
usage() {
    cat <<EOF
用法: $(basename "$0") [选项] <目录>

批量将目录下的所有 PDF 转为 Markdown（每份 PDF 输出到它旁边，文件名相同后缀 .md）。

选项:
  -r, --recursive    递归处理子目录
  -f, --force        强制覆盖已存在的 .md
  -h, --help         显示此帮助

示例:
  $(basename "$0") ~/Documents/scans
  $(basename "$0") -r ~/Documents/scans
  $(basename "$0") -rf ~/Documents/scans
EOF
}

# ---------- 解析选项 ----------
RECURSIVE=0
FORCE=0
while [ $# -gt 0 ]; do
    case "$1" in
        -r|--recursive) RECURSIVE=1; shift ;;
        -f|--force)     FORCE=1; shift ;;
        -h|--help)      usage; exit 0 ;;
        --)             shift; break ;;
        -*)             echo -e "${RED}❌ 未知选项: $1${NC}"; usage; exit 1 ;;
        *)              break ;;
    esac
done

if [ $# -ne 1 ]; then
    usage; exit 1
fi

TARGET="$1"
# 展开 ~
case "$TARGET" in
    '~') TARGET="$HOME" ;;
    '~/'*) TARGET="${HOME}/${TARGET#\~/}" ;;
esac

if [ ! -d "$TARGET" ]; then
    echo -e "${RED}❌ 目标不是目录: $TARGET${NC}"
    exit 1
fi
TARGET_DIR=$(cd "$TARGET" && pwd)

# ---------- 收集 PDF（兼容 bash 3.2，避免 mapfile） ----------
PDF_LIST=()
if [ "$RECURSIVE" = "1" ]; then
    while IFS= read -r -d '' f; do
        PDF_LIST+=("$f")
    done < <(find "$TARGET_DIR" -type f -iname '*.pdf' -print0 | LC_ALL=C sort -z)
else
    while IFS= read -r -d '' f; do
        PDF_LIST+=("$f")
    done < <(find "$TARGET_DIR" -maxdepth 1 -type f -iname '*.pdf' -print0 | LC_ALL=C sort -z)
fi

if [ ${#PDF_LIST[@]} -eq 0 ]; then
    echo -e "${RED}❌ 未找到任何 PDF 文件: $TARGET_DIR${NC}"
    exit 1
fi

# ---------- 启动横幅 ----------
echo -e "${BLUE}══════ scan2md-batch ══════${NC}"
echo -e "📁 目标目录 : $TARGET_DIR"
echo -e "🌐 API      : $API_BASE"
echo -e "🤖 模型     : $OLLAMA_MODEL"
echo -e "🔑 API_KEY  : $([ -n "$API_KEY" ] && echo '已设置' || echo '空')"
echo -e "⚙️  配置     : $CONF_STATUS"
echo -e "🔍 递归     : $([ "$RECURSIVE" = "1" ] && echo '是' || echo '否')"
echo -e "🔁 覆盖     : $([ "$FORCE" = "1" ] && echo '是' || echo '否')"
echo -e "📚 待处理   : ${#PDF_LIST[@]} 个 PDF"
echo

# ---------- 临时根目录（所有中间产物集中在这里，退出时自动清理） ----------
TEMP_ROOT="/tmp/scan2md_batch_$(date +%s)_$$"
mkdir -p "$TEMP_ROOT"
trap 'rm -rf "$TEMP_ROOT"' EXIT

# ---------- 内嵌 OCR 脚本（一次性写入，多个 PDF 复用） ----------
PY_SCRIPT="$TEMP_ROOT/ocr_api.py"
cat << 'PYEOF' > "$PY_SCRIPT"
import base64, requests, sys, os, re, time
from PIL import Image
import io

FOLDER = sys.argv[1]
OUTPUT_FILE = sys.argv[2]
API_BASE = sys.argv[3].rstrip('/')
API_URL = f"{API_BASE}/v1/chat/completions"
API_KEY = os.environ.get("API_KEY", "")
MODEL = os.environ.get("OLLAMA_MODEL", "")

VERIFY = not API_BASE.startswith("http://")

try:
    _LANCZOS = Image.Resampling.LANCZOS
except AttributeError:
    _LANCZOS = Image.LANCZOS

def compress_and_base64(image_path):
    with Image.open(image_path) as img:
        if max(img.size) > 1600:
            img.thumbnail((1600, 1600), _LANCZOS)
        if img.mode != 'RGB':
            img = img.convert('RGB')
        buffer = io.BytesIO()
        img.save(buffer, format="JPEG", quality=85)
        return base64.b64encode(buffer.getvalue()).decode('utf-8')

def ocr_image(image_path):
    if not MODEL:
        return "[错误: 未指定模型名称]"
    base64_image = compress_and_base64(image_path)
    headers = {}
    if API_KEY:
        headers["Authorization"] = f"Bearer {API_KEY}"
    payload = {
        "model": MODEL,
        "messages": [{
            "role": "user",
            "content": [
                {"type": "text", "text": "请逐字提取图片中的文字，保持原始段落格式。直接输出文字，不要解释。"},
                {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{base64_image}"}}
            ]
        }],
        "temperature": 0
    }
    try:
        res = requests.post(API_URL, json=payload, headers=headers,
                            timeout=180, verify=VERIFY)
        res.raise_for_status()
        return res.json()['choices'][0]['message']['content']
    except Exception as e:
        return f"[识别失败: {e}]"

if __name__ == "__main__":
    if not MODEL:
        print("[错误] 环境变量 OLLAMA_MODEL 为空。")
        sys.exit(1)
    files = sorted(
        [f for f in os.listdir(FOLDER) if f.startswith('page-') and f.endswith('.jpg')],
        key=lambda x: int(re.search(r'(\d+)', x).group(1))
    )
    if not files:
        print("[错误] 未找到任何 page-*.jpg 文件，请检查 pdftoppm 是否成功。")
        sys.exit(1)
    with open(OUTPUT_FILE, 'w', encoding='utf-8') as out_f:
        for idx, file in enumerate(files):
            print(f"   -> 正在处理第 {idx + 1}/{len(files)} 页...", flush=True)
            text = ocr_image(os.path.join(FOLDER, file))
            out_f.write(f"--- 第 {idx + 1} 页 ---\n\n{text.strip()}\n\n")
            out_f.flush()
            if idx < len(files) - 1:
                time.sleep(0.5)
PYEOF

# ---------- 单文件转换函数 ----------
# 返回值: 0=成功  1=失败  2=跳过
convert_one() {
    local pdf="$1"
    local out="${pdf%.*}.md"

    if [ -f "$out" ] && [ "$FORCE" != "1" ]; then
        echo -e "   ${YELLOW}⏭️  跳过（已存在 $(basename "$out")）${NC}"
        return 2
    fi

    local workdir
    workdir=$(mktemp -d "$TEMP_ROOT/pdf.XXXXXX")

    echo -e "   🔄 拆分 PDF..."
    if ! pdftoppm -jpeg -r 150 "$pdf" "$workdir/page" 2>"$workdir/pdftoppm.log"; then
        echo -e "   ${RED}❌ pdftoppm 拆分失败${NC}"
        tail -3 "$workdir/pdftoppm.log" 2>/dev/null | sed 's/^/      /'
        return 1
    fi

    echo -e "   🔄 调用 OCR..."
    if ! uv run --with requests --with pillow python "$PY_SCRIPT" \
         "$workdir" "$out" "$API_BASE" >"$workdir/ocr.log" 2>&1; then
        echo -e "   ${RED}❌ OCR 执行失败${NC}"
        tail -5 "$workdir/ocr.log" 2>/dev/null | sed 's/^/      /'
        return 1
    fi

    echo -e "   ${GREEN}✅ -> $(basename "$out")${NC}"
    return 0
}

# ---------- 主循环 ----------
TOTAL=${#PDF_LIST[@]}
SUCCESS=0
FAILED=0
SKIPPED=0
FAILED_LIST=()

idx=0
for pdf in "${PDF_LIST[@]}"; do
    idx=$((idx + 1))
    rel="${pdf#"$TARGET_DIR"/}"
    echo -e "${BLUE}[$idx/$TOTAL] 📄 $rel${NC}"

    convert_one "$pdf"
    rc=$?
    case $rc in
        0) SUCCESS=$((SUCCESS + 1)) ;;
        2) SKIPPED=$((SKIPPED + 1)) ;;
        *) FAILED=$((FAILED + 1)); FAILED_LIST+=("$rel") ;;
    esac
    echo
done

# ---------- 汇总 ----------
echo -e "${BLUE}────────── 汇总 ──────────${NC}"
echo -e "总计 ${TOTAL} | ${GREEN}成功 ${SUCCESS}${NC} | ${YELLOW}跳过 ${SKIPPED}${NC} | ${RED}失败 ${FAILED}${NC}"

if [ "$FAILED" -gt 0 ]; then
    echo -e "${RED}失败列表:${NC}"
    for f in "${FAILED_LIST[@]}"; do
        echo -e "  - $f"
    done
    exit 1
fi
exit 0
