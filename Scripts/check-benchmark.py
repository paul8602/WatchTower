#!/usr/bin/env python3
"""Check matched benchmarks and print paired medians for each workload."""
import csv
import math
import sys
from collections import defaultdict
from statistics import median

BASELINES = ("original", "phase1")
TARGETS = ("phase2", "phase4")
PAIRED = ("v112", "v120")
MODES = ("icon", "cpu", "panel", "both")


def read_measurements(path):
    groups = defaultdict(dict)
    with open(path, newline="", encoding="utf-8") as stream:
        for row in csv.DictReader(stream):
            revision, mode, run = (row.pop(k) for k in ("revision", "mode", "run"))
            group = groups[revision, mode]
            if revision not in BASELINES + TARGETS + PAIRED or mode not in MODES or run in group:
                raise ValueError(f"重复或未知记录 {revision} {mode} {run}")
            values = {k: float(v) for k, v in row.items()}
            if not all(math.isfinite(v) and v >= 0 for v in values.values()):
                raise ValueError(f"指标无效 {revision} {mode} {run}")
            seconds, samples = values["seconds"], values["samples"]
            if seconds < 599 or samples < seconds / (2.4 if mode in MODES[:2] else 1.1):
                raise ValueError(f"时长或采样次数不足 {revision} {mode} {run}")
            values["cpu_percent"] = 100 * values["cpu_s"] / seconds
            values["cpu_ms_per_sample"] = 1000 * values["cpu_s"] / samples
            group[run] = values
    revisions = {r for r, _ in groups}
    if revisions == set(PAIRED):
        baseline = PAIRED[0]
    elif revisions in [set(BASELINES + (target,)) for target in TARGETS]:
        baseline = "original"
    else:
        raise ValueError("需要 v112 与 v120，或原版、第一阶段与单一待测版本")
    runs = set(groups[baseline, "icon"])
    if len(runs) < 3 or any(set(groups[r, m]) != runs for r in revisions for m in MODES):
        raise ValueError("需要所有版本、四种场景、至少三轮完整的配对数据")
    return groups


def check(groups):
    failures = []
    paired = ("v120", "icon") in groups
    baseline, target = PAIRED if paired else ("phase1", next(r for r in TARGETS if (r, "icon") in groups))
    print(f"{baseline} → {target}")
    for mode in MODES:
        def med(rev, key):
            return median(row[key] for row in groups[rev, mode].values())

        print(mode)
        for key in ("cpu_s", "cpu_percent", "cpu_ms_per_sample", "mean_rss_mib",
                    "end_rss_mib", "interrupt_wakeups", "samples", "process_scans", "volume_queries"):
            old, new = med(baseline, key), med(target, key)
            print(f"  {key:20s} {old:9.4f} → {new:9.4f}")
        for run, row in groups[target, mode].items():
            if row["volume_queries"] != 0:
                failures.append(f"{mode} 第 {run} 轮在非磁盘页查询卷")
            if mode in MODES[:2] and row["process_scans"] != 0:
                failures.append(f"{mode} 第 {run} 轮在后台扫描进程")
            if mode in MODES[2:] and abs(row["process_scans"] - row["samples"]) > 1:
                failures.append(f"{mode} 第 {run} 轮排行扫描次数异常")
        if paired and mode in MODES[:2]:
            for run, row in groups[baseline, mode].items():
                if row["volume_queries"] or row["process_scans"]:
                    failures.append(f"{mode} 第 {run} 轮基线存在后台扫描或卷查询")
        # The original optimisation targeted strict savings over continuous
        # scans. For v1.2 the idle invariant is zero scans and volume queries.
        if not paired and mode in MODES[:2]:
            if med(target, "cpu_s") >= med("phase1", "cpu_s"):
                failures.append(f"{mode} 后台 CPU 时间未下降")
            if med(target, "interrupt_wakeups") > med("phase1", "interrupt_wakeups"):
                failures.append(f"{mode} 后台中断唤醒次数增加")
    return failures


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("用法: python3 Scripts/check-benchmark.py <compare.csv>")
    try:
        errors = check(read_measurements(sys.argv[1]))
    except (OSError, KeyError, TypeError, ValueError) as error:
        sys.exit(str(error))
    if errors:
        sys.exit("\n".join(errors))
    print("后台性能验收通过")
