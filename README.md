# scan2md

Convert scanned (image-based) PDFs into Markdown on macOS — rasterize each page to an image, then run OCR with a local or remote vision LLM over an OpenAI-compatible API.

[![Platform](https://img.shields.io/badge/Platform-macOS%20%7C%20Linux-lightgrey.svg)](#requirements)
[![Shell](https://img.shields.io/badge/Shell-Bash%203.2%2B-blue.svg)](https://www.gnu.org/software/bash/)
[![Python](https://img.shields.io/badge/Python-3.8%2B-blue.svg)](https://www.python.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

> 中文说明见 [README.zh-CN.md](README.zh-CN.md)

## What it does

Two shell scripts turn scanned PDFs into clean Markdown:

1. `pdftoppm` renders every page as a JPEG at 150 DPI.
2. An embedded Python script sends each page image to a vision-capable LLM via an OpenAI-compatible `/v1/chat/completions` endpoint.
3. The extracted text is written to a `.md` file next to the source PDF, one `--- Page N ---` section per page.

- **`scan2md.sh`** — convert a single PDF.
- **`scan2md_batch.sh`** — convert all PDFs in a directory (optionally recursive).

## Features

- **Single & batch modes** — process one file or a whole directory tree.
- **Rasterize then OCR** — `pdftoppm` splits pages, a vision LLM reads them.
- **OpenAI-compatible** — works with Ollama, vLLM, LM Studio, llama.cpp server, or any `/v1/chat/completions` endpoint.
- **Smart image preprocessing** — downscales to 1600 px, converts to RGB, re-encodes JPEG at quality 85, and base64-encodes before sending.
- **Per-page separators** — each page becomes a `--- Page N ---` section in the output Markdown.
- **Configuration file** — reads `~/.config/scan2md.conf` (or `$SCAN2MD_CONF`), syntax-checked before being sourced.
- **Batch conveniences** — recursive scan, skip-existing, force-overwrite, live progress, final summary and a failure list with proper exit codes.
- **Auto TLS** — plain `http://` endpoints skip TLS verification; `https://` endpoints verify normally.
- **Clean temp handling** — intermediate images are written under `/tmp` and removed on exit.

## How it works

```
PDF file(s)
   │
   ├─ pdftoppm -jpeg -r 150  →  page-1.jpg, page-2.jpg, …
   │
   ├─ compress & base64 (max 1600 px, JPEG q85)
   │
   ├─ POST {API_BASE}/v1/chat/completions
   │     (vision model, image_url content, temperature 0)
   │
   └─ write "--- Page N ---" + extracted text →  <same-name>.md
```

## Requirements

- macOS or Linux
- [Poppler](https://poppler.freedesktop.org/) — provides `pdftoppm`
- [uv](https://docs.astral.sh/uv/) — Python runner that auto-installs `requests` and `pillow`
- A vision-capable LLM served through an OpenAI-compatible endpoint

## Installation

### One-click (recommended)

```bash
git clone <your-repo-url>
cd scan2md
./install.sh
```

`install.sh` detects macOS, installs the dependencies (`poppler`, `uv`) via Homebrew, creates `~/.config/scan2md.conf` from the template (without overwriting an existing one), and makes the scripts executable.

### Manual

```bash
# 1. Install dependencies (macOS / Homebrew)
brew install poppler uv

# 2. Clone the repository
git clone <your-repo-url>
cd scan2md

# 3. Create your configuration file
mkdir -p ~/.config
cp scan2md.conf.example ~/.config/scan2md.conf
#    then edit it with your own API base / model / key

# 4. Make the scripts executable (if needed)
chmod +x scan2md.sh scan2md_batch.sh
```

> On Linux, install Poppler and uv with your distro's package manager or the uv installer script, then follow the manual configuration step above.

## Configuration

Configuration is loaded from `~/.config/scan2md.conf` (override with the `SCAN2MD_CONF` environment variable). It is plain shell syntax and is validated with `bash -n` before being sourced.

| Variable       | Description                                                     | Example                    |
|----------------|-----------------------------------------------------------------|----------------------------|
| `API_BASE`     | Base URL of the OpenAI-compatible API (no `/v1` suffix)         | `http://localhost:8000`    |
| `OLLAMA_MODEL` | Vision model name (must accept image input)                     | `your-vision-model`        |
| `API_KEY`      | API key; leave empty if the server needs no auth                | `""`                       |

A ready-to-copy template is provided as [`scan2md.conf.example`](scan2md.conf.example).

## Usage

### Single PDF

```bash
./scan2md.sh ~/Documents/scans/report.pdf
```

The Markdown output is written next to the source file: `~/Documents/scans/report.md`.

### Batch directory

```bash
./scan2md_batch.sh ~/Documents/scans
./scan2md_batch.sh -r ~/Documents/scans      # recurse into subdirectories
./scan2md_batch.sh -rf ~/Documents/scans     # recurse + overwrite existing .md
```

| Option            | Description                              |
|-------------------|------------------------------------------|
| `-r`, `--recursive` | Recurse into subdirectories             |
| `-f`, `--force`     | Overwrite existing `.md` files          |
| `-h`, `--help`      | Show help                               |

Each PDF is converted in place; a `.md` file with the same basename is created beside it.

## Notes & caveats

- OCR quality depends entirely on the vision model you point it at.
- Every page is sent individually; a small `0.5 s` delay between pages helps avoid rate limiting.
- The per-page HTTP timeout is `180 s`; very large scans may take a while.
- In single-file mode, an existing `.md` is overwritten; use batch mode's skip/force options to control this.
- Text is requested at `temperature 0` for deterministic, faithful transcription.

## Project structure

```
.
├── install.sh            # One-click setup script
├── scan2md.sh            # Single-PDF converter
├── scan2md_batch.sh      # Batch converter
├── scan2md.conf.example  # Configuration template (copy to ~/.config/scan2md.conf)
├── README.md             # This file
├── README.zh-CN.md       # 中文说明
└── LICENSE               # MIT License
```

## License

Distributed under the MIT License — see [LICENSE](LICENSE) for details.
