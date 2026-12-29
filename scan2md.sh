#!/bin/bash
set -uo pipefail
GREEN='\033[0;32m'; BLUE='\033[0;34m'; RED='\033[0;31m'; NC='\033[0m'

# ---------- 读取配置 ----------
CONF_FILE="${SCAN2MD_CONF:-$HOME/.config/scan2md.conf}"

if [ -f "$CONF_FILE" ]; then
    # 1) 先做语法检查，避免 source 失败时污染当前环境
    if ! bash -n "$CONF_FILE" 2>/dev/null; then
        echo -e "${RED}❌ 配置文件存在语法错误: $CONF_FILE${NC}"
        echo -e "${RED}   请检查后重试（可用 'bash -n \"$CONF_FILE\"' 查看详情）${NC}"
        exit 1
    fi
    # 2) 语法无误后再 source
    # shellcheck disable=SC1090
    if ! source "$CONF_FILE"; then
        echo -e "${RED}❌ 配置文件加载失败: $CONF_FILE${NC}"
        exit 1
    fi
    CONF_STATUS="loaded ($CONF_FILE)"
else
    CONF_STATUS="not found, using defaults"
fi

# 兜底默认值（配置里没写也能跑）
: "${API_BASE:=http://localhost:8000}"
: "${OLLAMA_MODEL:=}"
: "${API_KEY:=}"

export OLLAMA_MODEL
export API_KEY

# ---------- 依赖检查 ----------
for cmd in pdftoppm uv; do
    command -v "$cmd" >/dev/null || {
        echo -e "${RED}❌ 缺少依赖命令: $cmd${NC}"; exit 1; }
done

# ---------- 参数检查 ----------
if [ $# -ne 1 ]; then
    echo -e "${RED}用法: $0 <PDF文件路径>${NC}"
    exit 1
fi

PDF_FILE="$1"
# 展开 ~
case "$PDF_FILE" in
    '~') PDF_FILE="$HOME" ;;
    '~/'*) PDF_FILE="${HOME}/${PDF_FILE#\~/}" ;;
esac
# 若为相对路径但当前目录下不存在，尝试 ~
if [ ! -f "$PDF_FILE" ] && [ -f "$HOME/$PDF_FILE" ]; then
    PDF_FILE="$HOME/$PDF_FILE"
fi

if [ ! -f "$PDF_FILE" ]; then
    echo -e "${RED}❌ 文件不存在: $PDF_FILE${NC}"
    exit 1
fi

# 转绝对路径（保证输出 .md 落在原文件旁边）
PDF_ABS=$(cd "$(dirname "$PDF_FILE")" && pwd)/$(basename "$PDF_FILE")

echo -e "${BLUE}══════ scan2md (Config File Mode) ══════${NC}"
echo -e "📄 输入 PDF : $PDF_ABS"
echo -e "🌐 API      : $API_BASE"
echo -e "🤖 模型     : $OLLAMA_MODEL"
echo -e "🔑 API_KEY  : $([ -n "$API_KEY" ] && echo '已设置' || echo '空')"
echo -e "⚙️  配置     : $CONF_STATUS"

# ---------- 准备临时目录 ----------
TEMP_DIR="/tmp/scan2md_$(date +%s)_$$"
mkdir -p "$TEMP_DIR"
trap 'rm -rf "$TEMP_DIR"' EXIT
OUTPUT_MD="${PDF_ABS%.*}.md"

# ---------- 1/3 拆分 PDF ----------
echo -e "${BLUE}🔄 1/3 正在拆分 PDF 为图片...${NC}"
pdftoppm -jpeg -r 150 "$PDF_ABS" "$TEMP_DIR/page" || {
    echo -e "${RED}❌ pdftoppm 拆分失败${NC}"; exit 1;
}

# ---------- 2/3 内嵌 OCR 脚本 ----------
PY_SCRIPT="$TEMP_DIR/ocr_api.py"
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

# ---------- 3/3 运行 OCR ----------
echo -e "${BLUE}🔄 2/3 正在调用 OCR 模型 [$OLLAMA_MODEL]...${NC}"
uv run --with requests --with pillow python "$PY_SCRIPT" "$TEMP_DIR" "$OUTPUT_MD" "$API_BASE" || {
    echo -e "${RED}❌ OCR 执行失败${NC}"; exit 1;
}

echo -e "${GREEN}✅ 完美收官！Markdown 文件已生成: $OUTPUT_MD${NC}"
