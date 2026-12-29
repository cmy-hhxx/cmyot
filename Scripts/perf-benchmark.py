#!/usr/bin/env python3
"""Repeatable Build-Time & Runtime Performance Benchmark Harness for CotEditor.

Usage:
  python3 Scripts/perf-benchmark.py --build          # Measure warm Release 1-line incremental build + binary size
  python3 Scripts/perf-benchmark.py --runtime <app>  # Measure 4-scenario isolated runtime phys_footprint & wakeups
  python3 Scripts/perf-benchmark.py --all            # Run both build and runtime benchmarks
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
from collections import defaultdict

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD_PROCS = {
    "swift-frontend", "swiftc", "swift-driver", "clang", "ld", "dsymutil",
    "swiftlint", "xcodebuild", "SWBBuildService", "XCBBuildService",
    "actool", "ibtool", "metal", "metallib", "codesign", "xcstringstool",
}


def perf_jobs() -> int:
    try:
        v = int(subprocess.check_output(["sysctl", "-n", "hw.perflevel0.logicalcpu"], text=True).strip())
        return max(1, v)
    except Exception:
        return 4


def read_swap_mb() -> float:
    try:
        out = subprocess.check_output(["sysctl", "-n", "vm.swapusage"], text=True)
        m = re.search(r"used\s*=\s*([0-9.]+)([MG])", out)
        if m:
            return float(m.group(1)) * (1024.0 if m.group(2) == "G" else 1.0)
    except Exception:
        pass
    return -1.0


def sample_build_procs():
    try:
        out = subprocess.check_output(["ps", "-axo", "pid,rss,comm"], text=True, stderr=subprocess.DEVNULL)
    except Exception:
        return 0.0, 0.0, "", 0
    total_kb = 0
    max_kb = 0
    max_comm = ""
    swift_cnt = 0
    for line in out.splitlines()[1:]:
        parts = line.strip().split(None, 2)
        if len(parts) < 3:
            continue
        try:
            rss_kb = int(parts[1])
        except ValueError:
            continue
        comm = os.path.basename(parts[2])
        if comm in BUILD_PROCS:
            total_kb += rss_kb
            if rss_kb > max_kb:
                max_kb = rss_kb
                max_comm = comm
            if comm == "swift-frontend":
                swift_cnt += 1
    return total_kb / 1024.0, max_kb / 1024.0, max_comm, swift_cnt


def measure_xcodebuild(label: str, cmd: list[str], touch_file: str = ""):
    orig = None
    if touch_file:
        with open(touch_file, "rb") as f:
            orig = f.read()
        with open(touch_file, "ab") as f:
            f.write(b"\n// perf-benchmark-probe\n")
    try:
        env = os.environ.copy()
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        swap0 = read_swap_mb()
        t0 = time.monotonic()
        peak_tot = peak_single = 0.0
        peak_comm = ""
        peak_swift = 0
        peak_swap = swap0
        n = 0
        log_path = f"/tmp/cot_perf_{label}.log"
        with open(log_path, "w") as lf:
            proc = subprocess.Popen(cmd, cwd=REPO, env=env, stdout=lf, stderr=subprocess.STDOUT)
            while proc.poll() is None:
                tot, s_mb, s_comm, sc = sample_build_procs()
                n += 1
                if tot > peak_tot:
                    peak_tot = tot
                if s_mb > peak_single:
                    peak_single = s_mb
                    peak_comm = s_comm
                if sc > peak_swift:
                    peak_swift = sc
                if n % 8 == 0:
                    sw = read_swap_mb()
                    if sw > peak_swap:
                        peak_swap = sw
                time.sleep(0.25)
            rc = proc.returncode
        wall_s = round(time.monotonic() - t0, 2)
        return {
            "label": label,
            "rc": rc,
            "wall_s": wall_s,
            "peak_combined_rss_mb": round(peak_tot, 1),
            "peak_single_rss_mb": round(peak_single, 1),
            "peak_single_comm": peak_comm,
            "peak_swift_procs": peak_swift,
            "swap_delta_mb": round(peak_swap - swap0, 1),
            "log": log_path,
        }
    finally:
        if touch_file and orig is not None:
            with open(touch_file, "wb") as f:
                f.write(orig)


def prepare_bench_home(home: str):
    if os.path.exists(home):
        shutil.rmtree(home)
    os.makedirs(f"{home}/Library/Application Support", exist_ok=True)
    os.makedirs(f"{home}/Library/Preferences", exist_ok=True)
    os.makedirs(f"{home}/Library/Caches", exist_ok=True)
    for name in ("Cot", "CotEditor"):
        src = os.path.expanduser(f"~/Library/Application Support/{name}")
        if os.path.exists(src):
            subprocess.check_call(["cp", "-c", "-R", src, f"{home}/Library/Application Support/{name}"])
    for plist in ("local.cmy.Cot.plist", "com.coteditor.CotEditor.plist"):
        src = os.path.expanduser(f"~/Library/Preferences/{plist}")
        if os.path.exists(src):
            shutil.copy2(src, f"{home}/Library/Preferences/{plist}")


def footprint_info(pid: int):
    out = subprocess.run(["footprint", "--swapped", str(pid)], capture_output=True, text=True)
    fp = peak = "?"
    cats = {}
    for line in out.stdout.splitlines():
        m1 = re.search(r"phys_footprint:\s+([0-9.]+\s+\w+)", line)
        m2 = re.search(r"phys_footprint_peak:\s+([0-9.]+\s+\w+)", line)
        if m1:
            fp = m1.group(1)
        if m2:
            peak = m2.group(1)
        m3 = re.match(r"^\s+([0-9.]+\s+(?:MB|KB|GB))\s+[0-9.]+\s+\w+\s+[0-9.]+\s+\w+\s+[0-9.]+\s+\w+\s+\d+\s+(.+)$", line)
        if m3 and m3.group(2).strip() in ("IOSurface", "MALLOC_SMALL", "MALLOC_LARGE", "CG image", "CoreImage", "CG raster data", "__DATA"):
            cats[m3.group(2).strip()] = m3.group(1)
    return {"footprint": fp, "peak": peak, "categories": cats}


def run_runtime_suite(app_bin: str):
    results = {}
    large_file = "/tmp/cot-bench-large-5mb.md"
    if not os.path.exists(large_file) or os.path.getsize(large_file) < 4_800_000:
        block = (
            "## Performance Benchmark Section — Rendering & TextKit Stress Block\n\n"
            "The quick brown fox jumps over the lazy dog while `SwiftUI` and `NSTextView` "
            "layout syntax-highlighted Markdown & Swift code blocks at 120Hz.\n\n"
            "```swift\nstruct BenchmarkRow: Identifiable, Sendable {\n    let id: Int\n    let title: String\n    let value: Double\n}\n```\n\n"
        )
        with open(large_file, "w") as f:
            written = idx = 0
            while written < 5_000_000:
                chunk = f"### Entry {idx:05d}\n" + block
                f.write(chunk)
                written += len(chunk.encode("utf-8"))
                idx += 1

    # Scenario A & B: Cold launch + idle steady state
    home_ab = "/tmp/cot-perf-home-ab"
    prepare_bench_home(home_ab)
    env = os.environ.copy()
    env["HOME"] = home_ab
    proc = subprocess.Popen([app_bin, "-ApplePersistenceIgnoreState", "YES"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(0.6)
        t06 = footprint_info(proc.pid)
        time.sleep(2.4)
        t30 = footprint_info(proc.pid)
        time.sleep(5.0)
        t80 = footprint_info(proc.pid)
        top_out = subprocess.run(
            ["top", "-l", "3", "-s", "1", "-pid", str(proc.pid), "-stats", "pid,command,cpu,idlew,mem"],
            capture_output=True, text=True, timeout=15
        )
        idle_lines = [l.strip() for l in top_out.stdout.splitlines() if "CotEditor" in l]
        results["scenario_ab_cold_idle"] = {"t0.6s": t06, "t3.0s": t30, "t8.0s": t80, "idle_top": idle_lines}
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        shutil.rmtree(home_ab, ignore_errors=True)

    # Scenario C: 4.77 MB Markdown file
    home_c = "/tmp/cot-perf-home-c"
    prepare_bench_home(home_c)
    env["HOME"] = home_c
    proc = subprocess.Popen([app_bin, "-ApplePersistenceIgnoreState", "YES", large_file], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(10.0)
        results["scenario_c_5mb_md"] = footprint_info(proc.pid)
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        shutil.rmtree(home_c, ignore_errors=True)

    # Scenario D: 3x Heavy Panel Open/Close Cycle (Dashboard, Weekly Report, Settings)
    home_d = "/tmp/cot-perf-home-d"
    prepare_bench_home(home_d)
    env["HOME"] = home_d
    proc = subprocess.Popen([app_bin, "-ApplePersistenceIgnoreState", "YES"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    pid = proc.pid
    cycles = []
    try:
        time.sleep(7.0)
        subprocess.run(["osascript", "-e", f'tell application "System Events" to set frontmost of (first process whose unix id is {pid}) to true'], check=False)
        time.sleep(0.8)
        base = footprint_info(pid)
        for c in (1, 2, 3):
            subprocess.run(["osascript", "-e", f'tell application "System Events" to tell (first process whose unix id is {pid}) to click menu item "数据看板" of menu 1 of menu bar item "窗口" of menu bar 1'], check=False)
            time.sleep(2.5)
            dash_open = footprint_info(pid)
            subprocess.run(["osascript", "-e", f'tell application "System Events" to tell (first process whose unix id is {pid}) to key code 53'], check=False)
            time.sleep(1.5)
            subprocess.run(["osascript", "-e", f'tell application "System Events" to tell (first process whose unix id is {pid}) to click menu item 1 of menu 1 of menu bar item "周报" of menu bar 1'], check=False)
            time.sleep(2.0)
            wr_open = footprint_info(pid)
            subprocess.run(["osascript", "-e", f'tell application "System Events" to tell (first process whose unix id is {pid}) to key code 53'], check=False)
            time.sleep(1.5)
            subprocess.run(["osascript", "-e", f'tell application "System Events" to tell (first process whose unix id is {pid}) to keystroke "," using command down'], check=False)
            time.sleep(2.0)
            set_open = footprint_info(pid)
            subprocess.run(["osascript", "-e", f'tell application "System Events" to tell (first process whose unix id is {pid}) to keystroke "w" using command down'], check=False)
            time.sleep(2.5)
            all_closed = footprint_info(pid)
            cycles.append({"cycle": c, "dashboard_open": dash_open, "weekly_open": wr_open, "settings_open": set_open, "all_closed": all_closed})
        results["scenario_d_panel_cycles"] = {"baseline": base, "cycles": cycles}
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        shutil.rmtree(home_d, ignore_errors=True)

    return results


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--build", action="store_true")
    p.add_argument("--runtime", default="")
    p.add_argument("--all", action="store_true")
    p.add_argument("--json-out", default="")
    args = p.parse_args()

    out = {}
    jobs = str(perf_jobs())
    if args.build or args.all:
        base_cmd = [
            "xcodebuild", "-project", "CotEditor.xcodeproj", "-scheme", "CotEditor",
            "-configuration", "Release", "-destination", "platform=macOS",
            "-jobs", jobs, "-skipPackagePluginValidation", "-showBuildTimingSummary", "build",
        ]
        out["release_build"] = measure_xcodebuild("release_warm", base_cmd)
        out["release_leaf_edit"] = measure_xcodebuild(
            "release_leaf_edit", base_cmd,
            touch_file=os.path.join(REPO, "CotEditor/Sources/Analytics/AnalyticsDashboardView.swift"),
        )
        out["release_core_edit"] = measure_xcodebuild(
            "release_core_edit", base_cmd,
            touch_file=os.path.join(REPO, "CotEditor/Sources/Document Window/Text View/EditorTextView.swift"),
        )
        # Locate built binary
        dd_glob = subprocess.check_output(
            "ls -dt ~/Library/Developer/Xcode/DerivedData/CotEditor-*/Build/Products/Release/CotEditor.app/Contents/MacOS/CotEditor 2>/dev/null | head -1",
            shell=True, text=True
        ).strip()
        if dd_glob and os.path.exists(dd_glob):
            out["binary_path"] = dd_glob
            out["binary_mb"] = round(os.path.getsize(dd_glob) / 1024 / 1024, 2)

    runtime_bin = args.runtime or out.get("binary_path", "")
    if (args.runtime or args.all) and runtime_bin and os.path.exists(runtime_bin):
        out["runtime"] = run_runtime_suite(runtime_bin)

    txt = json.dumps(out, indent=2, ensure_ascii=False)
    print(txt)
    if args.json_out:
        with open(args.json_out, "w") as f:
            f.write(txt)


if __name__ == "__main__":
    main()
