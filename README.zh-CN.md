# scan2md

在 macOS 上把扫描版（图片型）PDF 转为 Markdown —— 先把每页栅格化为图片，再调用本地或远程的视觉大模型，通过 OpenAI 兼容接口逐页 OCR 提取文字。

[![Platform](https://img.shields.io/badge/Platform-macOS%20%7C%20Linux-lightgrey.svg)](#环境要求)
[![Shell](https://img.shields.io/badge/Shell-Bash%203.2%2B-blue.svg)](https://www.gnu.org/software/bash/)
[![Python](https://img.shields.io/badge/Python-3.8%2B-blue.svg)](https://www.python.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

> English version: [README.md](README.md)

## 功能简介

两个 shell 脚本把扫描版 PDF 转为干净的 Markdown：

1. `pdftoppm` 以 150 DPI 把每一页渲染成 JPEG 图片。
2. 内嵌的 Python 脚本把每页图片发送给视觉大模型，走 OpenAI 兼容的 `/v1/chat/completions` 接口。
3. 提取出的文字写入源 PDF 旁边的 `.md` 文件，每页对应一个 `--- 第 N 页 ---` 段落。

- **`scan2md.sh`** —— 转换单个 PDF。
- **`scan2md_batch.sh`** —— 批量转换某个目录下的所有 PDF（可选递归子目录）。

## 特性

- **单文件 & 批量两种模式** —— 处理一个文件或整个目录树。
- **先栅格化再 OCR** —— `pdftoppm` 拆页，视觉大模型读图。
- **OpenAI 兼容** —— 支持 Ollama、vLLM、LM Studio、llama.cpp server 或任意 `/v1/chat/completions` 接口。
- **智能图片预处理** —— 缩放到 1600 px、转为 RGB、按 JPEG 质量 85 重编码、再 base64 后发送。
- **逐页分隔** —— 输出 Markdown 中每页为 `--- 第 N 页 ---` 段落。
- **配置文件** —— 读取 `~/.config/scan2md.conf`（或 `$SCAN2MD_CONF`），source 前先做语法检查。
- **批量便捷功能** —— 递归扫描、跳过已存在、强制覆盖、实时进度、最终汇总与失败列表，并返回正确的退出码。
- **自动 TLS** —— 明文 `http://` 接口跳过 TLS 校验；`https://` 接口正常校验。
- **临时文件干净清理** —— 中间图片写在 `/tmp`，退出时自动删除。

## 工作原理

```
PDF 文件
   │
   ├─ pdftoppm -jpeg -r 150  →  page-1.jpg, page-2.jpg, …
   │
   ├─ 压缩并 base64（最大 1600 px，JPEG 质量 85）
   │
   ├─ POST {API_BASE}/v1/chat/completions
   │     （视觉模型，image_url 内容，temperature 0）
   │
   └─ 写入 "--- 第 N 页 ---" + 提取文字 →  <同名>.md
```

## 环境要求

- macOS 或 Linux
- [Poppler](https://poppler.freedesktop.org/) —— 提供 `pdftoppm`
- [uv](https://docs.astral.sh/uv/) —— Python 运行器，会自动安装 `requests` 和 `pillow`
- 一个通过 OpenAI 兼容接口提供的、支持图片输入的视觉大模型

## 安装

### 一键安装（推荐）

```bash
git clone <your-repo-url>
cd scan2md
./install.sh
```

`install.sh` 会检测 macOS，通过 Homebrew 安装依赖（`poppler`、`uv`），从模板创建 `~/.config/scan2md.conf`（不会覆盖已有配置），并赋予脚本可执行权限。

### 手动安装

```bash
# 1. 安装依赖（macOS / Homebrew）
brew install poppler uv

# 2. 克隆仓库
git clone <your-repo-url>
cd scan2md

# 3. 创建配置文件
mkdir -p ~/.config
cp scan2md.conf.example ~/.config/scan2md.conf
#    然后修改为你自己的 API 地址 / 模型 / 密钥

# 4. 赋予脚本可执行权限（如需要）
chmod +x scan2md.sh scan2md_batch.sh
```

> Linux 下请用发行版包管理器或 uv 官方脚本安装 Poppler 与 uv，再按上面的手动配置步骤操作。

## 配置

配置从 `~/.config/scan2md.conf` 加载（可用 `SCAN2MD_CONF` 环境变量覆盖路径）。它是纯 shell 语法，source 前会用 `bash -n` 校验。

| 变量           | 说明                                       | 示例                    |
|----------------|--------------------------------------------|--------------------------|
| `API_BASE`     | OpenAI 兼容接口的 base URL（不含 `/v1`）    | `http://localhost:8000`  |
| `OLLAMA_MODEL` | 视觉模型名称（必须支持图片输入）            | `your-vision-model`      |
| `API_KEY`      | API 密钥；服务端无需鉴权时留空              | `""`                     |

可直接复制的模板见 [`scan2md.conf.example`](scan2md.conf.example)。

## 使用

### 单个 PDF

```bash
./scan2md.sh ~/Documents/scans/report.pdf
```

Markdown 输出在源文件旁边：`~/Documents/scans/report.md`。

### 批量目录

```bash
./scan2md_batch.sh ~/Documents/scans
./scan2md_batch.sh -r ~/Documents/scans      # 递归子目录
./scan2md_batch.sh -rf ~/Documents/scans     # 递归 + 覆盖已有 .md
```

| 选项                 | 说明                    |
|----------------------|-------------------------|
| `-r`, `--recursive`  | 递归处理子目录          |
| `-f`, `--force`      | 覆盖已存在的 `.md` 文件 |
| `-h`, `--help`       | 显示帮助                |

每个 PDF 原地转换，同名 `.md` 生成在它旁边。

## 注意事项

- OCR 质量完全取决于你所配置的视觉模型。
- 每页单独发送，页与页之间有 `0.5 s` 间隔以避免触发限流。
- 每页的 HTTP 超时为 `180 s`；超大扫描件可能耗时较长。
- 单文件模式下会覆盖已有的同名 `.md`；批量模式可用 skip / force 选项控制。
- 以 `temperature 0` 请求，保证转录忠实、结果可复现。

## 项目结构

```
.
├── install.sh            # 一键安装脚本
├── scan2md.sh            # 单文件转换脚本
├── scan2md_batch.sh      # 批量转换脚本
├── scan2md.conf.example  # 配置模板（复制到 ~/.config/scan2md.conf）
├── README.md             # English README
├── README.zh-CN.md       # 本文件（中文说明）
└── LICENSE               # MIT 许可证
```

## 许可证

基于 MIT 许可证发布 —— 详见 [LICENSE](LICENSE)。
