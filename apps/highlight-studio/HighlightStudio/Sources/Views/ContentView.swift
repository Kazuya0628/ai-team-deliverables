import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// 1画面構成（design.md §8）。Sidebar / プレビュー＋再生操作 / タイムライン / 候補一覧 / 進捗。
struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var player: PlayerController

    private let videoExtensions: Set<String> = ["mp4", "mov", "mkv", "m4v", "avi"]
    private let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aiff", "aif", "flac"]

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            VStack(spacing: 8) {
                PreviewPlayerView(player: player.player)
                    .frame(minHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                playbackControls

                Divider()

                TimelineView()

                Divider()

                HighlightsListView()
                    .frame(minHeight: 160)

                progressFooter
            }
            .padding(12)
        }
        .navigationTitle("highlight-studio")
        .toolbar {
            ToolbarItemGroup {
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
                    Label("AI連携", systemImage: "arrow.left.arrow.right.square")
                }
                .accessibilityLabel("外部 AI との JSON 入出力を行います")

                Button {
                    appState.showExportSheet = true
                } label: {
                    Label("書き出し", systemImage: "square.and.arrow.up")
                }
                .accessibilityLabel("動画を書き出します")
                .disabled(appState.document == nil)
            }
        }
        // 動画・音楽の選択ダイアログ
        .fileImporter(
            isPresented: $appState.showVideoImporter,
            allowedContentTypes: [.movie, .mpeg4Movie],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                appState.addVideos(at: urls)
            case .failure(let error):
                appState.statusMessage = "動画の選択に失敗しました: \(error.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $appState.showMusicImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    appState.addMusic(at: url)
                }
            case .failure(let error):
                appState.statusMessage = "曲の選択に失敗しました: \(error.localizedDescription)"
            }
        }
        // シート
        .sheet(isPresented: $appState.showAnalysisSheet) {
            AnalysisOptionsSheet()
        }
        .sheet(isPresented: $appState.showExchangeSheet) {
            ExchangeSheet()
        }
        .sheet(isPresented: $appState.showExportSheet) {
            ExportSheet()
        }
        // ドラッグ＆ドロップ取り込み
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedURLs(urls)
            return true
        }
    }

    // MARK: - 再生コントロール

    private var playbackControls: some View {
        HStack(spacing: 12) {
            Button {
                player.togglePlay()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 24)
            }
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(player.isPlaying ? "一時停止" : "再生")
            .disabled(player.duration <= 0)

            Button {
                player.stop()
            } label: {
                Image(systemName: "stop.fill")
            }
            .accessibilityLabel("停止")
            .disabled(player.duration <= 0)

            let rangeUpper: Double = max(player.duration, 0.001)
            let sliderValue: Double = min(max(player.currentTime, 0), rangeUpper)
            Slider(
                value: Binding(
                    get: { sliderValue },
                    set: { newValue in player.seek(to: newValue) }
                ),
                in: 0...rangeUpper
            )
            .accessibilityLabel("再生位置")

            Text(formatSeconds(player.currentTime))
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)
            Text("/")
                .foregroundStyle(.secondary)
            Text(formatSeconds(player.duration))
                .monospacedDigit()
                .frame(width: 56, alignment: .leading)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 進捗フッタ

    private var progressFooter: some View {
        HStack(spacing: 12) {
            if appState.isProxying {
                ProgressView()
                Text("プロキシ生成中…").font(.caption)
            }
            if appState.isAnalyzing {
                ProgressView(value: max(appState.analysisProgress, 0.01))
                Text(String(format: "解析中… %d%%", Int(appState.analysisProgress * 100))).font(.caption)
            }
            if appState.isExporting {
                ProgressView(value: max(appState.exportProgress, 0.01))
                Text(String(format: "書き出し中… %d%%", Int(appState.exportProgress * 100))).font(.caption)
            }
            Text(appState.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
        }
        .frame(minHeight: 22)
    }

    // MARK: - ドロップ処理

    private func handleDroppedURLs(_ urls: [URL]) {
        var videos: [URL] = []
        var audios: [URL] = []
        for url in urls where url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if videoExtensions.contains(ext) {
                videos.append(url)
            } else if audioExtensions.contains(ext) {
                audios.append(url)
            }
        }
        if !videos.isEmpty {
            appState.addVideos(at: videos)
        }
        for audio in audios {
            appState.addMusic(at: audio)
        }
        if videos.isEmpty && audios.isEmpty {
            appState.statusMessage = "対応していないファイルです（動画: mp4/mov/mkv 等、音声: m4a/mp3/wav/aiff/flac）"
        }
    }

    // MARK: - 表示ヘルパー

    private func formatSeconds(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let minutes = total / 60
        let remainder = total % 60
        return String(format: "%d:%02d", minutes, remainder)
    }
}
