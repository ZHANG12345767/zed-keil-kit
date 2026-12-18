#!/usr/bin/env python3
"""keil2clangd.py — 从 Keil µVision 工程 (.uvprojx) 生成 compile_commands.json

用途：让 clangd（Zed / VS Code / CLion 的 C/C++ 语言服务器）知道 Keil 工程的
      头文件路径和宏定义，从而实现跨文件跳转、补全、查找引用。

用法：
    python keil2clangd.py <工程目录或 .uvprojx 路径> [更多路径 ...] [--target 名字]

示例：
    python keil2clangd.py "D:\\zq\\Firmware\\87_RDM\\Modbus\\AC88_Modbus_N32G031_XP3319_V103_261130"
    python keil2clangd.py .            # 在当前目录及子目录里找 .uvprojx

生成位置：与 .uvprojx 同级的工程根目录（.uvprojx 所在目录的上一级）下的
          compile_commands.json —— clangd 会从源文件所在目录逐级向上查找。
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

C_EXTS = {".c"}
KEIL_TOOLCHAIN_INCLUDES = [
    r"C:\Keil_v5\ARM\ARMCLANG\include",   # ARM Compiler 6 (clang 系) 的标准头
    r"C:\Keil_v5\ARM\ARMCC\include",      # ARM Compiler 5 的标准头（兜底）
]


def local(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def find_all(node: ET.Element, name: str):
    return [c for c in node.iter() if local(c.tag) == name]


def text_of(node: ET.Element, name: str) -> str:
    for c in node:
        if local(c.tag) == name:
            return (c.text or "").strip()
    return ""


def split_list(raw: str) -> list[str]:
    """Keil 用 , 或 ; 或空格分隔宏定义候选项。"""
    raw = raw.replace(",", ";").replace(" ", ";")
    return [x.strip() for x in raw.split(";") if x.strip()]


def parse_uvprojx(uvprojx: Path) -> dict:
    tree = ET.parse(uvprojx)
    root = tree.getroot()
    proj_dir = uvprojx.parent

    targets: list[dict] = []
    for tgt in [n for n in root.iter() if local(n.tag) == "Target"]:
        name = text_of(tgt, "TargetName") or uvprojx.stem
        includes: list[str] = []
        defines: list[str] = []
        sources: list[str] = []

        # 目标级 IncludePath / Define：<Target><TargetOption><TargetArmAds><Cads><VariousControls>
        for vc in find_all(tgt, "VariousControls"):
            inc = text_of(vc, "IncludePath")
            dfn = text_of(vc, "Define")
            if inc:
                includes += split_list(inc.replace("\\", "/"))
            if dfn:
                defines += split_list(dfn)

        # 源文件：<Files><File><FilePath>  (FileType 1 = C, 8 = C++)
        for f in [n for n in tgt.iter() if local(n.tag) == "File"]:
            fp = text_of(f, "FilePath")
            if fp and Path(fp).suffix.lower() in C_EXTS:
                sources.append(fp)

        def resolve(p: str) -> str:
            return os.path.normpath(str(proj_dir / p.replace("/", os.sep)))

        targets.append(
            {
                "name": name,
                "includes": [resolve(i) for i in includes if i],
                "defines": defines,
                "sources": sorted({resolve(s) for s in sources}),
            }
        )
    return {"uvprojx": uvprojx, "project_dir": proj_dir, "targets": targets}


def build_command(src: str, includes: list[str], defines: list[str], target_cpu: str) -> str:
    parts = ["clang", "--target=arm-none-eabi", f"-mcpu={target_cpu}", "-mthumb"]
    parts += ["-std=gnu11", "-Wno-everything", "-ferror-limit=0"]
    for d in defines:
        parts.append(f"-D{d}" if "=" in d else f"-D{d}=1")
    for inc in includes:
        if os.path.isdir(inc):
            parts.append(f"-I{inc}")
    parts += ["-c", src, "-o", "NUL"]
    return " ".join(f'"{p}"' if " " in p else p for p in parts)


def main() -> int:
    ap = argparse.ArgumentParser(description="Keil .uvprojx -> compile_commands.json")
    ap.add_argument("paths", nargs="+", help="工程目录或 .uvprojx 文件")
    ap.add_argument("--cpu", default="cortex-m0", help="目标内核（默认 cortex-m0）")
    ap.add_argument("--target", default=None, help="只导出指定 Target 名")
    ap.add_argument("--dry-run", action="store_true", help="只打印结果，不写文件")
    args = ap.parse_args()

    uvprojx_files: list[Path] = []
    for raw in args.paths:
        p = Path(raw).expanduser().resolve()
        if p.is_file() and p.suffix.lower() == ".uvprojx":
            uvprojx_files.append(p)
        elif p.is_dir():
            uvprojx_files += sorted(p.rglob("*.uvprojx"))
        else:
            print(f"[skip] 不是 .uvprojx 也不存在: {p}", file=sys.stderr)

    if not uvprojx_files:
        print("没有找到 .uvprojx 工程文件", file=sys.stderr)
        return 1

    for uv in uvprojx_files:
        info = parse_uvprojx(uv)
        project_root = info["project_dir"].parent
        entries: list[dict] = []
        seen: set[str] = set()

        for tgt in info["targets"]:
            if args.target and tgt["name"] != args.target:
                continue
            for src in tgt["sources"]:
                if src in seen:
                    continue
                seen.add(src)
                entries.append(
                    {
                        "directory": str(project_root),
                        "file": src,
                        "command": build_command(src, tgt["includes"], tgt["defines"], args.cpu),
                    }
                )

        out = project_root / "compile_commands.json"
        print(f"工程: {uv}")
        print(f"  Target: {', '.join(t['name'] for t in info['targets'])}")
        for t in info["targets"]:
            print(f"  include: {len(t['includes'])} 个 | define: {t['defines']} | C 源文件: {len(t['sources'])}")
        print(f"  输出: {out}  ({len(entries)} 条编译命令)")

        if args.dry_run:
            print(json.dumps(entries[:2], ensure_ascii=False, indent=2))
            continue

        out.write_text(json.dumps(entries, ensure_ascii=False, indent=2), encoding="utf-8")
        print("  已写入。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())