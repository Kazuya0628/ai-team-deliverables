import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - 解析設定シート

/// 解析オプション＋自動編集オプションの編集と、全媒体再解析の実行。
struct AnalysisOptionsSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("解析設定")
                .font(.headline)
            Form {
                Section("サンプリング") {
                    sliderRow("サンプル FPS",
                              value: $appState.analysisOptions.sampleFPS,
                              range: 1...24, format: "%.1f fps")
                    sliderRow("顔検出 FPS",
                              value: $appState.analysisOptions.faceFPS,
                              range: 0.5...12, format: "%.1f fps")
                    sliderRow("最小シーン長",
                              value: $appState.analysisOptions.minSegment,
                              range: 0.5...10, format: "%.1f 秒")
                    sliderRow("最大シーン長",
                              value: $appState.analysisOptions.maxSegment,
                              range: 4...60, format: "%.1f 秒")
                }
                Section("スコア重み") {
                    sliderRow("動き", value: $appState.analysisOptions.weights.motion,
                              range: 0...1, format: "%.2f")
                    sliderRow("顔", value: $appState.analysisOptions.weights.face,
                              range: 0...1, format: "%.2f")
                    sliderRow("音声", value: $appState.analysisOptions.weights.audio,
                              range: 0...1, format: "%.2f")
                    sliderRow("鮮明さ", value: $appState.analysisOptions.weights.sharpness,
                              range: 0...1, format: "%.2f")
                }
            }
            .frame(height: 220)

            Text("自動編集設定")
                .font(.headline)
            Form {
                Section {
                    sliderRow("目標尺",
                              value: Binding(
                                get: { appState.autoEditOptions.targetDuration },
                                set: { appState.autoEditOptions.targetDuration = $0 }
                              ),
                              range: 10...180, format: "%.0f 秒")
                    Stepper(value: Binding(
                        get: { appState.autoEditOptions.minClipBeats },
                        set: {
                            appState.autoEditOptions.minClipBeats = max(1, min($0, appState.autoEditOptions.maxClipBeats))
                        }
                    ), in: 1...64) {
                        Text("最短クリップ拍数: \(appState.autoEditOptions.minClipBeats)")
                    }
                    Stepper(value: Binding(
                        get: { appState.autoEditOptions.maxClipBeats },
                        set: {
                            appState.autoEditOptions.maxClipBeats = max(appState.autoEditOptions.minClipBeats + 1, min($0, 64))
                        }
                    ), in: 2...64) {
                        Text("最長クリップ拍数: \(appState.autoEditOptions.maxClipBeats)")
                    }
                    Toggle("スコア順に並べる（オフ: 時系列）",
                           isOn: $appState.autoEditOptions.sortByScore)
                    Toggle("トランジションを追加",
                           isOn: $appState.autoEditOptions.addTransitions)
                    TextField("オープニングタイトル（空欄でなし）",
                              text: Binding(
                                get: { appState.autoEditOptions.openingTitle ?? "" },
                                set: { appState.autoEditOptions.openingTitle = $0.isEmpty ? nil : $0 }
                              ))
                }
            }
            .frame(height: 220)

            HStack {
                Spacer()
                Button("閉じる") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("この設定で全媒体を再解析") {
                    dismiss()
                    appState.runAnalysis()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(appState.mediaItems.isEmpty || appState.isAnalyzing)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func sliderRow(_ title: String,
                           value: Binding<Double>,
                           range: ClosedRange<Double>,
                           format: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .frame(width: 120, alignment: .leading)
            Slider(value: value, in: range)
            Text(String(format: format, value.wrappedValue))
                .monospacedDigit()
                .frame(width: 64, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - AI 連携シート

/// 候補・拍データの JSON 書き出し／読み込み（NSSavePanel / NSOpenPanel 使用）。
struct ExchangeSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("AI 連携（JSON 入出力）")
                .font(.headline)
            Text("ハイライト候補・媒体情報・拍データを JSON ファイルとして外部 AI とやり取りします。")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button {
                    if let url = showSavePanel(title: "JSON を書き出す",
                                               nameFieldStringValue: "highlights.json",
                                               allowedTypes: [.json]) {
                        appState.writeExchange(to: url)
                    }
                } label: {
                    Label("JSON を書き出す…", systemImage: "square.and.arrow.up")
                }
                .accessibilityLabel("候補データを JSON ファイルに書き出します")
                .disabled(appState.candidates.isEmpty && appState.beatInfo == nil)

                Button {
                    if let url = showOpenPanel(title: "JSON を読み込む", allowedTypes: [.json]) {
                        appState.readExchange(from: url)
                    }
                } label: {
                    Label("JSON を読み込む…", systemImage: "square.and.arrow.down")
                }
                .accessibilityLabel("外部 AI の解析結果を JSON ファイルから読み込みます")
            }

            if !appState.exchangeWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("読み込み警告（\(appState.exchangeWarnings.count) 件）")
                        .font(.caption).bold()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(appState.exchangeWarnings, id: \.self) { warning in
                                Text(warning)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(maxHeight: 120)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.08)))
            }

            Spacer()
            HStack {
                Text(appState.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("閉じる") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 360)
    }
}

// MARK: - 書き出しシート

/// コーデック・解像度の選択と NSSavePanel による MP4 書き出し。
struct ExportSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var fileName: String = "highlight.mp4"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("書き出し")
                .font(.headline)
            Form {
                Section("設定") {
                    Picker("コーデック", selection: $appState.exportCodec) {
                        Text("H.264").tag(ExportService.Codec.h264)
                        Text("HEVC").tag(ExportService.Codec.hevc)
                    }
                    Picker("解像度", selection: $appState.exportResolution) {
                        Text("元の解像度").tag(ExportResolution.original)
                        Text("フルHD (1920x1080)").tag(ExportResolution.fullHD)
                    }
                    if appState.exportResolution == .original {
                        Text("5.3K 元ファイルはフルHD 書き出しを推奨します。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    TextField("ファイル名", text: $fileName)
                }
            }
            if appState.isExporting {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: max(appState.exportProgress, 0.01))
                    Text(String(format: "書き出し中… %d%%", Int(appState.exportProgress * 100)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Text(appState.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("閉じる") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(appState.isExporting)
                Button("書き出す…") {
                    let safeName: String
                    if fileName.pathExtension.lowercased() == "mp4" {
                        safeName = fileName
                    } else {
                        safeName = fileName + ".mp4"
                    }
                    if let url = showSavePanel(title: "動画を書き出す",
                                               nameFieldStringValue: safeName,
                                               allowedTypes: [.mpeg4Movie]) {
                        appState.exportVideo(to: url)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("保存先を選んで動画を書き出します")
                .disabled(appState.document == nil || appState.isExporting)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

// MARK: - ファイルダイアログヘルパー

/// 保存ダイアログ（research §8: SwiftUI fileImporter より NSSavePanel が安定）。
@MainActor
private func showSavePanel(title: String,
                           nameFieldStringValue: String,
                           allowedTypes: [UTType]) -> URL? {
    let panel = NSSavePanel()
    panel.title = title
    panel.nameFieldStringValue = nameFieldStringValue
    panel.allowedContentTypes = allowedTypes
    panel.canCreateDirectories = true
    let response = panel.runModal()
    if response == .OK {
        return panel.url
    }
    return nil
}

/// 読み込みダイアログ（単一ファイル選択）。
@MainActor
private func showOpenPanel(title: String,
                           allowedTypes: [UTType]) -> URL? {
    let panel = NSOpenPanel()
    panel.title = title
    panel.allowedContentTypes = allowedTypes
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    let response = panel.runModal()
    if response == .OK, let url = panel.url {
        return url
    }
    return nil
}
