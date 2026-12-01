import SwiftUI

/// サイドバー: 取り込みボタン・メディア一覧・音楽情報・解析進捗（design.md §8）。
struct SidebarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        List {
            Section("取り込み") {
                Button {
                    appState.showVideoImporter = true
                } label: {
                    Label("動画を追加", systemImage: "plus.square.on.square")
                }
                .accessibilityLabel("動画ファイルを追加します")

                Button {
                    appState.showMusicImporter = true
                } label: {
                    Label("曲を追加", systemImage: "music.note")
                }
                .accessibilityLabel("音楽ファイルを追加します")
            }

            Section("メディア（\(appState.mediaItems.count) 件）") {
                if appState.mediaItems.isEmpty {
                    Text("動画がありません。ドラッグ＆ドロップでも追加できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(appState.mediaItems) { item in
                    mediaRow(item)
                }
            }

            Section("音楽") {
                if let info = appState.beatInfo {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.sourceName ?? "曲")
                            .lineLimit(1)
                        Text(String(format: "%.1f BPM・%d 拍", info.bpm, info.beats.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("曲が未選択")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("解析・編集") {
                if appState.isAnalyzing {
                    VStack(alignment: .leading, spacing: 2) {
                        ProgressView(value: max(appState.analysisProgress, 0.01))
                        Text(String(format: "解析中… %d%%", Int(appState.analysisProgress * 100)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if appState.isProxying {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("プロキシ生成中…").font(.caption)
                    }
                }
                Text("候補 \(appState.candidates.count) 件・採用 \(appState.adoptedCandidateIDs.count) 件")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    appState.runAnalysis()
                } label: {
                    Label("解析実行", systemImage: "wand.and.stars")
                }
                .accessibilityLabel("ハイライト解析を実行します")
                .disabled(appState.mediaItems.isEmpty || appState.isAnalyzing)

                Button {
                    appState.runAutoEdit()
                } label: {
                    Label("自動編集", systemImage: "scissors")
                }
                .accessibilityLabel("採用候補から自動編集します")
                .disabled(appState.candidates.isEmpty || appState.isAnalyzing)

                Button {
                    appState.showExchangeSheet = true
                } label: {
                    Label("AI連携…", systemImage: "arrow.left.arrow.right.square")
                }
                .accessibilityLabel("外部 AI との JSON 入出力を行います")

                Button {
                    appState.showExportSheet = true
                } label: {
                    Label("書き出し…", systemImage: "square.and.arrow.up")
                }
                .accessibilityLabel("動画を書き出します")
                .disabled(appState.document == nil)
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: - 行ビュー

    private func mediaRow(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.fileName)
                .lineLimit(1)
                .font(.callout)
            HStack(spacing: 8) {
                Text(String(format: "%.1f 秒", item.duration))
                Text("\(item.displayWidth)x\(item.displayHeight)")
                Text(stateText(item.analysisState))
                    .foregroundStyle(stateColor(item.analysisState))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if case .failed(let message) = item.analysisState {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 1)
    }

    private func stateText(_ state: AnalysisState) -> String {
        switch state {
        case .pending:
            return "未解析"
        case .running:
            return "解析中"
        case .done:
            return "解析済み"
        case .failed:
            return "失敗"
        }
    }

    private func stateColor(_ state: AnalysisState) -> Color {
        switch state {
        case .pending:
            return .secondary
        case .running:
            return .orange
        case .done:
            return .green
        case .failed:
            return .red
        }
    }
}
