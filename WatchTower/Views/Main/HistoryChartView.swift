import SwiftUI

struct HistoryChartView: View {
    @Environment(\.palette) private var palette
    let tab: MetricTab
    let timeline: HistoryTimeline
    let incidents: [Incident]
    let history: ProcessHistory?

    init(tab: MetricTab, timeline: HistoryTimeline, incidents: [Incident] = [],
         history: ProcessHistory? = nil, initialTime: Date? = nil) {
        self.tab = tab
        self.timeline = timeline
        self.incidents = incidents
        self.history = tab == .cpu || tab == .memory ? history : nil
        _selected = State(initialValue: initialTime.map { HistorySelection(time: $0, in: timeline) })
    }

    @State private var span = 3600
    @State private var selected: HistorySelection?
    @State private var hover: Date?

    private var tint: Color {
        switch tab {
        case .cpu: return palette.success
        case .memory: return palette.accent
        case .network: return palette.wiredMemory
        case .disk: return palette.accent
        case .gpu: return palette.accent
        }
    }

    private var start: Date {
        let normal = timeline.windowStart(span: Double(span))
        return max(timeline.cutoff, min(normal, selected?.time ?? normal))
    }

    var body: some View {
        let visibleStart = start
        let points = timeline.points.filter { $0.end > visibleStart || $0.date == visibleStart }
        let visibleEvents = incidents.filter { $0.lastHigh >= visibleStart }
        let detail = selected.flatMap { pin in visibleEvents.last { $0.contains(pin.time) } }
        let cursor = selected ?? HistorySelection(time: hover ?? timeline.now, in: timeline)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tab.title + (tab.isThroughput ? "吞吐趋势" : "趋势"))
                    .font(.headline)
                Spacer()
                HStack(spacing: 2) {
                    ForEach([300, 900, 3600], id: \.self) { seconds in
                        Button {
                            span = seconds
                        } label: {
                            Text(seconds == 3600 ? "1 小时" : "\(seconds / 60) 分钟")
                                .font(.system(size: 12, weight: span == seconds ? .semibold : .regular))
                                .foregroundStyle(span == seconds ? palette.primaryText : palette.secondaryText)
                                .frame(width: 66, height: 23)
                                .background(span == seconds ? palette.cardElevated : .clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(span == seconds ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(palette.tabBar, in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: span) { _, _ in reset() }
            }
            readout(cursor)
                .frame(height: 26)
            HistoryPlot(tab: tab, points: points, incidents: visibleEvents,
                        recorded: history?.spans ?? [], start: visibleStart, end: timeline.now, tint: tint,
                        marker: cursor, locked: selected != nil, hover: $hover) { date in
                selected = HistorySelection(time: date, in: timeline)
            }
            .frame(height: 154)
            HStack(spacing: 14) {
                if points.contains(where: \.isSummary) {
                    HStack(spacing: 5) {
                        Capsule().fill(tint).frame(width: 13, height: 2)
                        Text("分钟均值")
                    }
                    HStack(spacing: 5) {
                        Circle().fill(palette.peak).frame(width: 6, height: 6)
                        Text("分钟峰值")
                    }
                    Text("最近 15 分钟为原始读数")
                } else {
                    Text("原始读数")
                }
                if let history, history.count > 0 {
                    Button {
                        if let latest = history.latest { select(latest.time) }
                    } label: {
                        Label("最近明细", systemImage: "record.circle")
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("点按或拖动查看")
            }
            .foregroundStyle(palette.secondaryText)
            .font(.caption)
            if let history, let selected {
                let frame = history.frame(at: selected.time)
                HStack {
                    Text("进程明细").fontWeight(.medium)
                    Spacer()
                    stepButton(history.adjacent(to: frame?.time ?? selected.time, forward: false), forward: false)
                    stepButton(history.adjacent(to: frame?.time ?? selected.time, forward: true), forward: true)
                }
                .font(.callout)
                if let frame {
                    ProcessReview(tab: tab, frame: frame, summary: selected.point?.isSummary == true)
                        .id(frame.time)
                } else {
                    Text("该时刻没有进程明细。开启详细记录后可回看采到的进程。")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }
            }
            if !visibleEvents.isEmpty {
                Divider()
                IncidentPicker(incidents: visibleEvents, selected: detail?.id) { event in
                    let time = event.reviewTime >= visibleStart ? event.reviewTime : event.lastHigh
                    selected = HistorySelection(time: time, in: timeline)
                }
                if let detail { IncidentDetailView(incident: detail) }
            }
        }
        .foregroundStyle(palette.primaryText)
        .padding(16)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 14))
        .onChange(of: timeline.now) { old, now in
            if now < old || (selected?.time ?? now) < timeline.cutoff { reset() }
        }
    }

    private func select(_ date: Date) {
        selected = HistorySelection(time: date, in: timeline)
    }

    private func stepButton(_ date: Date?, forward: Bool) -> some View {
        Button {
            if let date { select(date) }
        } label: {
            Label(forward ? "下一帧" : "上一帧", systemImage: forward ? "chevron.right" : "chevron.left")
        }
        .buttonStyle(.borderless)
        .disabled(date == nil)
    }

    @ViewBuilder
    private func readout(_ cursor: HistorySelection) -> some View {
        let selected = selected != nil
        let point = cursor.point
        HStack(spacing: 10) {
            Label(selected ? "已选" : (hover == nil ? "实时" : "预览"),
                  systemImage: selected ? "pin.fill" : (hover == nil ? "dot.radiowaves.left.and.right" : "scope"))
                .foregroundStyle(selected ? palette.peak : palette.accent)
                .fontWeight(.medium)
            Text(cursor.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                .foregroundStyle(palette.secondaryText)
            if let point {
                if point.isSummary { Text("分钟均值").foregroundStyle(palette.secondaryText) }
                Text(tab.formatTrend(point.value))
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                if let peak = point.peak {
                    Text("峰值 " + tab.formatTrend(peak)).foregroundStyle(palette.peak)
                } else {
                    Text("原始读数").foregroundStyle(palette.secondaryText)
                }
            } else {
                Text("无数据").foregroundStyle(palette.secondaryText)
            }
            Spacer(minLength: 2)
            if selected {
                Button(action: reset) {
                    Label("返回实时", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
    }

    private func reset() {
        selected = nil
        hover = nil
    }
}

private struct HistoryPlot: View {
    @Environment(\.palette) private var palette
    let tab: MetricTab
    let points: [HistoryPoint]
    let incidents: [Incident]
    let recorded: [ClosedRange<Date>]
    let start: Date
    let end: Date
    let tint: Color
    let marker: HistorySelection
    let locked: Bool
    @Binding var hover: Date?
    let select: (Date) -> Void

    private var duration: TimeInterval { end.timeIntervalSince(start) }
    private var ceiling: Double {
        guard tab.isThroughput else { return 100 }
        let peak = points.reduce(0.0) { max($0, $1.peak ?? $1.value) }
        return max(4, peak * 1.1)
    }

    var body: some View {
        let top = ceiling
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 0) {
                ForEach([1.0, 0.5, 0.0], id: \.self) { factor in
                    if factor < 1 { Spacer(minLength: 0) }
                    Text(tab.formatTrend(top * factor))
                }
            }
            .frame(height: 130)
            .frame(minWidth: tab.isThroughput ? 68 : 34, alignment: .trailing)
            VStack(spacing: 6) {
                GeometryReader { proxy in
                    Canvas { context, size in
                        draw(&context, size: size, top: top)
                    }
                    .overlay {
                        if points.isEmpty {
                            Text("这段时间暂无数据")
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(palette.card)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        let time = date(at: event.location.x, width: proxy.size.width)
                        let tolerance = 6 * duration / max(proxy.size.width, 1)
                        if event.location.y < 16,
                           let anchor = incidents.reversed().lazy.flatMap(\.spans).first(where: {
                               $0.upperBound >= start && abs(time.timeIntervalSince(max(start, $0.lowerBound))) <= tolerance
                           }) {
                            select(max(start, anchor.lowerBound))
                        } else {
                            select(time)
                        }
                    })
                    .onContinuousHover { phase in
                        if case .active(let p) = phase {
                            if !locked { hover = date(at: p.x, width: proxy.size.width) }
                        } else { hover = nil }
                    }
                    .accessibilityLabel("趋势时间轴")
                    .accessibilityAdjustableAction { direction in
                        if direction == .increment {
                            if let point = points.first(where: { $0.date > marker.time }) { select(point.date) }
                        } else if let point = points.last(where: { $0.date < marker.time }) {
                            select(point.date)
                        }
                    }
                }
                .frame(height: 130)
                HStack(spacing: 0) {
                    ForEach(0...4, id: \.self) { i in
                        if i > 0 { Spacer(minLength: 0) }
                        let date = start.addingTimeInterval(duration * Double(i) / 4)
                        if duration < 300 {
                            Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                        } else {
                            Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        }
                    }
                }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(palette.secondaryText)
    }

    private func date(at x: CGFloat, width: CGFloat) -> Date {
        start.addingTimeInterval(min(1, max(0, x / max(1, width))) * duration)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, top: Double) {
        let baseline = size.height - 6
        func x(_ time: Date) -> CGFloat { max(0, time.timeIntervalSince(start) / duration) * size.width }
        func y(_ value: Double) -> CGFloat { baseline - min(1, value / top) * (baseline - 6) }
        func dot(_ center: CGPoint, radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
            var grid = Path()
            grid.move(to: CGPoint(x: 0, y: y(top * fraction)))
            grid.addLine(to: CGPoint(x: size.width, y: y(top * fraction)))
            context.stroke(grid, with: .color(palette.separator), lineWidth: 1)
        }
        for interval in recorded where interval.upperBound >= start {
            let left = min(x(interval.lowerBound), size.width - 2)
            let bar = CGRect(x: left, y: size.height - 3, width: max(2, x(interval.upperBound) - left), height: 3)
            context.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(palette.accent))
        }
        for event in incidents {
            var mark = Path()
            for span in event.spans where span.upperBound >= start {
                let left = min(x(span.lowerBound), size.width - 4)
                let width = max(4, x(span.upperBound) - left)
                mark.addRoundedRect(in: CGRect(x: left, y: 0, width: width, height: 5),
                                    cornerSize: CGSize(width: 2, height: 2))
            }
            context.fill(mark, with: .color(palette.warning))
        }
        var line = Path(), area = Path(), peaks = Path(), isolated = Path()
        var last: HistoryPoint?
        for point in points {
            let a = CGPoint(x: x(point.date), y: y(point.value))
            let b = CGPoint(x: x(point.end), y: a.y)
            let connected = last?.segment == point.segment && last?.end == point.date
            if connected {
                line.addLine(to: a)
                area.addLine(to: a)
            } else {
                if let last { area.addLine(to: CGPoint(x: x(last.end), y: baseline)) }
                line.move(to: a)
                area.move(to: CGPoint(x: a.x, y: baseline))
                area.addLine(to: a)
                isolated.addPath(dot(a, radius: 2))
            }
            line.addLine(to: b)
            area.addLine(to: b)
            if let peak = point.peak {
                peaks.addPath(dot(CGPoint(x: (a.x + b.x) / 2, y: y(peak)), radius: 2.1))
            }
            last = point
        }
        if let last { area.addLine(to: CGPoint(x: x(last.end), y: baseline)) }
        context.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.23), tint.opacity(0.02)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: baseline)))
        context.stroke(line, with: .color(tint), lineWidth: 1.7)
        context.fill(isolated, with: .color(tint))
        context.fill(peaks, with: .color(palette.peak))
        let px = min(size.width, x(marker.time))
        if locked || hover != nil {
            var rule = Path()
            rule.move(to: CGPoint(x: px, y: 0))
            rule.addLine(to: CGPoint(x: px, y: size.height))
            context.stroke(rule, with: .color(palette.secondaryText), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        if let value = marker.point?.value {
            let center = CGPoint(x: min(size.width - 4, max(4, px)), y: y(value))
            context.fill(dot(center, radius: 5), with: .color(palette.card))
            context.fill(dot(center, radius: 3.5), with: .color(locked ? palette.peak : tint))
        }
    }
}
