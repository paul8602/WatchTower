import SwiftUI

struct MetricPageSwitcher: View {
    let tab: MetricTab
    let snapshot: MetricsSnapshot
    var compact: Bool = true

    var body: some View {
        switch tab {
        case .cpu:
            CPUPageView(snapshot: snapshot.cpu, compact: compact, processLimit: compact ? 5 : 10)
        case .network:
            NetworkPageView(snapshot: snapshot.network, compact: compact)
        case .gpu:
            GPUPageView(snapshot: snapshot.gpu, compact: compact)
        case .disk:
            DiskPageView(snapshot: snapshot.disk, compact: compact)
        case .memory:
            MemoryPageView(snapshot: snapshot.memory, compact: compact, processLimit: compact ? 5 : 10)
        }
    }
}
