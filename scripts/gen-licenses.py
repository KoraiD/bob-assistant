#!/usr/bin/env python3
"""Write the full license texts of what ships inside BOB.app (code review SUP-03).

MIT and Apache-2.0 ask that each component's copyright notice or license text travels with the binary. This
collects them for the Rust crates in the release build (normal dependencies for macOS arm64), the npm packages
bundled into the UI (production dependencies), llama.cpp and whisper.cpp. Usage: gen-licenses.py OUTPUT_FILE
"""
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
NAMES = ("LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE")


def license_files(folder: pathlib.Path):
    if not folder.is_dir():
        return []
    return sorted(f for f in folder.iterdir() if f.is_file() and f.name.upper().startswith(NAMES))


def rust_crates():
    meta = json.loads(subprocess.check_output(
        ["cargo", "metadata", "--format-version", "1", "--filter-platform", "aarch64-apple-darwin", "--locked"],
        cwd=ROOT / "src-tauri", text=True))
    pkgs = {p["id"]: p for p in meta["packages"]}
    nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
    seen, todo = set(), list(meta["workspace_members"])
    while todo:
        pid = todo.pop()
        if pid in seen:
            continue
        seen.add(pid)
        for dep in nodes[pid]["deps"]:
            if any(k["kind"] is None for k in dep["dep_kinds"]):
                todo.append(dep["pkg"])
    members = set(meta["workspace_members"])
    for pid in sorted(seen - members, key=lambda i: (pkgs[i]["name"], pkgs[i]["version"])):
        p = pkgs[pid]
        authors = "; ".join(p.get("authors") or [])
        yield f'{p["name"]} {p["version"]} (Rust crate)', (p.get("license") or "see files") + (
            f" (authors: {authors})" if authors else ""), license_files(
            pathlib.Path(p["manifest_path"]).parent)


def npm_packages():
    out = subprocess.check_output(["npm", "ls", "--omit=dev", "--all", "--parseable", "--long"], cwd=ROOT, text=True)
    done = set()
    for line in out.splitlines():
        path = pathlib.Path(line.split(":")[0])
        pj = path / "package.json"
        if path == ROOT or not pj.is_file() or path in done:
            continue
        done.add(path)
        info = json.loads(pj.read_text())
        lic = info.get("license") or "see files"
        yield f'{info["name"]} {info["version"]} (npm package)', lic if isinstance(lic, str) else str(lic), license_files(path)


def main(output: str):
    parts = ["Licenses of the components inside BOB.app. BOB's own license is in LICENSE.\n"]
    parts.append("=" * 78 + "\nllama.cpp (llama-server, ggml): see LICENSE-llama.cpp in this folder.\n")
    whisper = ROOT / "scripts" / "licenses" / "whisper.cpp-LICENSE"
    parts.append("=" * 78 + "\nwhisper.cpp (whisper.framework, ggml), MIT\n\n" + whisper.read_text())
    count = 0
    for title, lic, files in [*rust_crates(), *npm_packages()]:
        body = "\n\n".join(f"--- {f.name} ---\n{f.read_text(errors='replace').strip()}" for f in files)
        parts.append("=" * 78 + f"\n{title}, {lic}\n\n" + (body or "(this package ships no license file; license as declared above)"))
        count += 1
    pathlib.Path(output).write_text("\n\n".join(parts) + "\n")
    print(f"{count} packages -> {output}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
