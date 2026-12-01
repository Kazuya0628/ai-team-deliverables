import SwiftUI

/// ハイライト候補一覧（design.md §8）。チェックで自動編集の採用対象にする。
struct HighlightsListView: View {
    @EnvironmentObject var appState: AppState

    /// 表示時は score 降順にソート（Engine が降順で返す前提の保険）
    private var sortedCandidates: [HighlightCandidate] {
        appState.candidates.sorted { $0.score > $1.score }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("ハイライト候補（\(appState.candidates.count) 件）")
                    .font(.headline)
                Spacer()
                Button("すべて採用") {
                    appState.adoptAll()
                }
                .disabled(appState.candidates.isEmpty)
                .font(.caption)
                Button("すべて解除") {
                    appState.adoptNone()
                }
                .disabled(appState.adoptedCandidateIDs.isEmpty)
                .font(.caption)
            }
            .padding(.horizontal, 4)

            if appState.candidates.isEmpty {
                VStack(spacing: 4) {
                    Text("候補がありません。動画を追加して解析を実行してください。")
                        .foregroundStyle(.secondary)
                    if appState.isAnalyzing {
                        ProgressView(value: max(appState.analysisProgress, 0.01))
                            .frame(maxWidth: 320)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                List {
                    ForEach(sortedCandidates) { candidate in
                        candidateRow(candidate)
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: - 行

    private func candidateRow(_ candidate: HighlightCandidate) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(
                get: {
                    appState.adoptedCandidateIDs.contains(candidate.id)
                },
                set: { _ in
                    appState.toggleAdoption(id: candidate.id)
                }
            ))
            .labelsHidden()
            .accessibilityLabel("候補「\(candidate.label ?? "候補")」を採用")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(candidate.label ?? "候補")
                        .font(.callout)
                        .bold()
                        .lineLimit(1)
                    sourceBadge(candidate.source)
                    Spacer()
                    Text(String(format: "%.2f 秒〜 %.2f 秒（%.1f 秒）",
                                candidate.start, candidate.end, candidate.duration))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                scoreBar(candidate.score)
                HStack(spacing: 12) {
                    metricText("動き", candidate.motionScore)
                    metricText("顔", candidate.faceScore)
                    metricText("音", candidate.audioScore)
                    metricText("鮮明", candidate.sharpnessScore)
                    Text(String(format: "score %.2f", candidate.score))
                        .bold()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(candidate.reasons.joined(separator: "・"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: - 部品

    private func sourceBadge(_ source: CandidateSource) -> some View {
        Text(source == .local ? "local" : "AI")
            .font(.caption2)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                Capsule().fill(source == .local ? Color.gray.opacity(0.2) : Color.purple.opacity(0.2))
            )
    }

    /// score のバー（シンプルな Rectangle 幅表現。dataviz は使わない）
    private func scoreBar(_ value: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.gray.opacity(0.15))
                Rectangle()
                    .fill(Color.blue.opacity(0.7))
                    .frame(width: geometry.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private func metricText(_ name: String, _ value: Double) -> some View {
        Text("\(name) \(String(format: "%.2f", value))")
    }
}
