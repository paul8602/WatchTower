#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
RUNS=${RUNS:-3}
SECONDS_PER_RUN=${SECONDS_PER_RUN:-60}
if [[ "$RUNS" != <1-> || "$SECONDS_PER_RUN" != <4-> ]]; then
    echo "RUNS 必须是正整数，SECONDS_PER_RUN 必须是至少 4 秒的整数" >&2
    exit 1
fi
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
DEV=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

# Instrument actual enumeration calls, including any in-flight sample at the cutoff.
compile_benchmark() {
    local src="$1/WatchTower" target="$2" dir="$OUT/$2"
    local -a flags=()
    local -a extra=()
    mkdir -p "$dir"
    cp -R "$src/Metrics" "$dir/"
    awk '{print} /func allPIDs\(/ {print "        BenchCounters.scan()"; n++} END {if(n!=1)exit 1}' \
        "$src/Metrics/ProcessSampler.swift" > "$dir/Metrics/ProcessSampler.swift"
    awk '{print} /func volumes\(\)/ {print "        BenchCounters.query()"; n++} END {if(n!=1)exit 1}' \
        "$src/Metrics/DiskSampler.swift" > "$dir/Metrics/DiskSampler.swift"
    if [[ -e "$dir/Metrics/SamplingDemand.swift" ]]; then flags+=(-D ON_DEMAND); fi
    if [[ -e "$dir/Metrics/HistoryStore.swift" ]]; then flags+=(-D HOURLY_HISTORY); fi
    if [[ -e "$dir/Metrics/IncidentStore.swift" ]]; then flags+=(-D INCIDENTS); fi
    if [[ -e "$dir/Metrics/ProcessHistory.swift" ]]; then flags+=(-D RECORDING); fi
    if [[ "$target" == v112 || "$target" == v120 ]]; then flags+=(-D PAIRED); fi
    if [[ -d "$src/Notifications" ]]; then extra=("$src"/Notifications/**/*.swift); fi
    "$DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" \
        -sdk "$DEV/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" \
        -plugin-path "$DEV/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins" \
        -parse-as-library -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" "${flags[@]}" \
        "$dir"/Metrics/**/*.swift "${extra[@]}" "$src"/{Theme,Views}/**/*.swift "$ROOT/Scripts/Benchmark.swift" -o "$dir/bench"
}

header='mode,seconds,samples,cpu_s,end_rss_mib,interrupt_wakeups,first_ms,second_ms,mean_rss_mib,process_scans,volume_queries'
modes=(icon cpu panel both)
if [[ "${1:-}" == --recording ]]; then
    compile_benchmark "$ROOT" session
    "$OUT/session/bench" recording 3600
    exit 0
fi
if [[ "${1:-}" != --compare && "${1:-}" != --paired ]]; then
    compile_benchmark "${1:-$ROOT}" single
    echo "$header"
    for ((iteration=1; iteration<=RUNS; iteration++)); do
        for mode in "${modes[@]}"; do
            "$OUT/single/bench" "$mode" "$SECONDS_PER_RUN"
        done
    done
    exit 0
fi

if [[ "$1" == --paired && $# == 2 ]]; then
    compile_benchmark "$2" v112
    compile_benchmark "$ROOT" v120
    versions=(v112 v120)
elif [[ "$1" == --compare && $# == 3 ]]; then
    compile_benchmark "$2" original
    compile_benchmark "$3" phase1
    compile_benchmark "$ROOT" phase4
    versions=(original phase1 phase4)
else
    echo "用法: $0 --paired 1.1.2源码目录 | --recording | --compare 原版源码根目录 第一阶段源码根目录" >&2
    exit 1
fi
echo "revision,run,$header"
for ((iteration=1; iteration<=RUNS; iteration++)); do
    echo "$(date '+%F %T') 开始第 $iteration 轮" >&2
    jobs_to_wait=()
    for mode in "${modes[@]}"; do
        for version in "${versions[@]}"; do
            "$OUT/$version/bench" "$mode" "$SECONDS_PER_RUN" > "$OUT/$version/$mode.csv" &
            jobs_to_wait+=($!)
            sleep 0.1
        done
    done
    failed=0
    for pid in "${jobs_to_wait[@]}"; do wait "$pid" || failed=1; done
    if (( failed )); then echo "测量进程异常退出" >&2; exit 1; fi
    for version in "${versions[@]}"; do
        for mode in "${modes[@]}"; do
            echo "$version,$iteration,$(< "$OUT/$version/$mode.csv")"
        done
    done
    # Rotate the launch order between matched rounds.
    versions=("${versions[@]:1}" "${versions[1]}")
done
