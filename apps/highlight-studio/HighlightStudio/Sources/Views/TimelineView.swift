import SwiftUI

/// タイムライン表示: ルーラ（秒＋拍）＋クリップ列＋トリミングハンドル（design.md §8）。
/// 注意: SwiftUI の TimelineView と同名だが、本アプリ内ではこのビューを優先使用する
/// （SwiftUI 側の TimelineView は本アプリでは使わない）。
struct TimelineView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var player: PlayerController

    /// 1 秒あたりの描画幅（ズームはフェーズ1では固定）
    private let pixelsPerSecond: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let doc = appState.document {
                header(document: doc)
                timelineBody(document: doc)
                clipActionButtons
            } else {
                guide
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: - ヘッダ

    private func header(document doc: TimelineDocument) -> some View {
        HStack(spacing: 12) {
            Text(doc.title.isEmpty ? "タイムライン" : doc.title)
                .font(.headline)
            Text("\(doc.clips.count) クリップ")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(String(format: "全長 %.1f 秒", doc.totalDuration))
                .font(.caption)
                .foregroundStyle(.secondary)
            if !doc.beats.isEmpty {
                Text(String(format: "拍同期（%.0f BPM）", doc.bpm ?? 0))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                appState.rebuildPreview()
            } label: {
                Label("プレビュー再構築", systemImage: "arrow.clockwise")
            }
            .accessibilityLabel("プレビューを再構築します")
            .font(.caption)
        }
    }

    // MARK: - タイムライン本体

    private func timelineBody(document doc: TimelineDocument) -> some View {
        let contentWidth: CGFloat = max(CGFloat(doc.totalDuration) * pixelsPerSecond + 60, 400)
        let totalHeight: CGFloat = 26 + 4 + 44
        return ScrollView(.horizontal, showsIndicators: true) {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    rulerView(document: doc)
                        .frame(width: contentWidth, height: 26, alignment: .topLeading)
                    clipsLayer(document: doc)
                        .frame(width: contentWidth, height: 44, alignment: .topLeading)
                }
                // 再生ヘッド
                Rectangle()
                    .fill(Color.red.opacity(0.8))
                    .frame(width: 1.5, height: totalHeight)
                    .offset(x: CGFloat(max(0, player.currentTime) * Double(pixelsPerSecond)))
                    .allowsHitTesting(false)
            }
            .padding(.trailing, 60)
        }
        .frame(height: totalHeight + 16)
        .background(Color.gray.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - ルーラ

    private func rulerView(document doc: TimelineDocument) -> some View {
        let tickCount: Int = Int(ceil(doc.totalDuration)) + 1
        let visibleBeats: [Double] = doc.beats.filter { $0 >= 0 && $0 <= doc.totalDuration }
        return ZStack(alignment: .topLeading) {
            ForEach(0..<max(tickCount, 1), id: \.self) { second in
                if second % 10 == 0 {
                    VStack(alignment: .leading, spacing: 0) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.45))
                            .frame(width: 1, height: 10)
                        Text("\(second)s")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .offset(x: CGFloat(Double(second) * Double(pixelsPerSecond)))
                } else {
                    Rectangle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 1, height: 5)
                        .offset(x: CGFloat(Double(second) * Double(pixelsPerSecond)))
                }
            }
            ForEach(visibleBeats, id: \.self) { beat in
                Rectangle()
                    .fill(Color.blue.opacity(0.45))
                    .frame(width: 1, height: 24)
                    .offset(x: CGFloat(beat * Double(pixelsPerSecond)))
            }
        }
    }

    // MARK: - クリップ列

    private func clipsLayer(document doc: TimelineDocument) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.gray.opacity(0.10))
            ForEach(doc.clips) { clip in
                let index: Int = doc.clips.firstIndex(where: { $0.id == clip.id }) ?? 0
                let mediaDuration: Double = appState.mediaItems
                    .first(where: { $0.id == clip.mediaID })?.duration ?? 0
                TimelineClipView(
                    clip: clip,
                    index: index,
                    mediaDuration: mediaDuration,
                    pixelsPerSecond: Double(pixelsPerSecond),
                    isSelected: appState.selectedClipID == clip.id,
                    onSelect: {
                        appState.selectedClipID = clip.id
                    },
                    onTrim: { newIn, newOut in
                        appState.trimClip(id: clip.id, newIn: newIn, newOut: newOut)
                    }
                )
                .offset(x: CGFloat(clip.timelineStart * Double(pixelsPerSecond)))
            }
        }
    }

    // MARK: - クリップ操作ボタン

    private var clipActionButtons: some View {
        HStack(spacing: 10) {
            Button {
                if let id = appState.selectedClipID {
                    appState.moveClip(id: id, offset: -1)
                }
            } label: {
                Label("◀ 移動", systemImage: "arrow.left")
            }
            .accessibilityLabel("選択中のクリップを前へ移動します")
            .disabled(appState.selectedClip == nil)

            Button {
                if let id = appState.selectedClipID {
                    appState.moveClip(id: id, offset: 1)
                }
            } label: {
                Label("移動 ▶", systemImage: "arrow.right")
            }
            .accessibilityLabel("選択中のクリップを後ろへ移動します")
            .disabled(appState.selectedClip == nil)

            Button(role: .destructive) {
                if let id = appState.selectedClipID {
                    appState.deleteClip(id: id)
                }
            } label: {
                Label("削除", systemImage: "trash")
            }
            .keyboardShortcut(.delete, modifiers: [])
            .accessibilityLabel("選択中のクリップを削除します")
            .disabled(appState.selectedClip == nil)

            Text("選択クリップの両端をドラッグでトリミングできます")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: - ガイド

    private var guide: some View {
        VStack(spacing: 6) {
            Image(systemName: "film.stack")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("自動編集を実行するとタイムラインが表示されます")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

// MARK: - クリップ1個のビュー

/// クリップ本体。ドラッグ中の見た目はローカル @State に持ち、確定値だけ AppState へ渡す。
private struct TimelineClipView: View {
    let clip: TimelineClip
    let index: Int
    let mediaDuration: Double
    let pixelsPerSecond: Double
    let isSelected: Bool
    let onSelect: () -> Void
    let onTrim: (Double, Double) -> Void

    @State private var draftIn: Double?
    @State private var draftOut: Double?

    private var displayIn: Double { draftIn ?? clip.sourceIn }
    private var displayOut: Double { draftOut ?? clip.sourceOut }

    var body: some View {
        let width: CGFloat = max((displayOut - displayIn) * pixelsPerSecond, 6)
        let handleSpace: CGFloat = isSelected ? 16 : 0
        let bodyWidth: CGFloat = max(width - handleSpace, 6)
        return HStack(spacing: 0) {
            if isSelected {
                Rectangle()
                    .fill(Color.orange.opacity(0.9))
                    .frame(width: 8, height: 36)
                    .contentShape(Rectangle())
                    .gesture(leftTrimGesture)
                    .accessibilityLabel("先頭側トリミングハンドル")
            }
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(isSelected ? Color.blue.opacity(0.35) : Color.blue.opacity(0.20))
                VStack(spacing: 1) {
                    Text("\(index + 1)")
                        .font(.caption2).bold()
                    Text(String(format: "%.1fs", displayOut - displayIn))
                        .font(.caption2)
                }
                .foregroundStyle(.primary)
            }
            .frame(width: bodyWidth, height: 36)
            .contentShape(Rectangle())
            .onTapGesture {
                onSelect()
            }
            if isSelected {
                Rectangle()
                    .fill(Color.orange.opacity(0.9))
                    .frame(width: 8, height: 36)
                    .contentShape(Rectangle())
                    .gesture(rightTrimGesture)
                    .accessibilityLabel("末尾側トリミングハンドル")
            }
        }
        .frame(width: width, height: 36)
        .overlay(
            RoundedRectangle(cornerRadius: 3)
                .stroke(isSelected ? Color.orange : Color.blue.opacity(0.5),
                        lineWidth: isSelected ? 2 : 1)
        )
        .offset(x: CGFloat((displayIn - clip.sourceIn) * pixelsPerSecond))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("クリップ \(index + 1)、\(String(format: "%.1f", displayOut - displayIn)) 秒")
    }

    // 左ハンドル: sourceIn を動かす（下限 0、sourceOut - 0.5 まで）
    private var leftTrimGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let dx: Double = Double(value.translation.width) / pixelsPerSecond
                draftIn = max(0, min(clip.sourceIn + dx, clip.sourceOut - 0.5))
            }
            .onEnded { _ in
                if let newIn = draftIn {
                    onTrim(newIn, clip.sourceOut)
                }
                draftIn = nil
            }
    }

    // 右ハンドル: sourceOut を動かす（sourceIn + 0.5 以上、媒体長以下）
    private var rightTrimGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let dx: Double = Double(value.translation.width) / pixelsPerSecond
                let upperLimit: Double = max(mediaDuration, clip.sourceOut)
                draftOut = max(clip.sourceIn + 0.5, min(clip.sourceOut + dx, upperLimit))
            }
            .onEnded { _ in
                if let newOut = draftOut {
                    onTrim(clip.sourceIn, newOut)
                }
                draftOut = nil
            }
    }
}
