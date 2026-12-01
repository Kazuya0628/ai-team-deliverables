//
//  ExportService.swift
//  HighlightStudio — Engine/Export
//
//  MP4 書き出し（AVAssetExportSession プリセット経由・design.md §6/§7.7 + research.md §7 に忠実）。
//
//  【API 方針】design.md §7.7 の指示どおり旧 export 経路を使う:
//  - exportAsynchronously + withCheckedThrowingContinuation（新 export(to:as:) は未確認につき不使用）
//  - 進捗は session.progress（Float 0〜1）を 100ms ごとにポーリングして通知
//    （旧 API のため deprecated 警告の恐れがあるが、design.md の指示どおり許容する）
//  - キャンセルはフェーズ1スコープ外（TODO(フェーズ2)）
//

import AVFoundation
import Foundation

final class ExportService: Sendable {

    // MARK: Codec（design.md §6 契約どおり）

    enum Codec: String, CaseIterable, Sendable { case h264, hevc }

    // MARK: エラー

    enum ExportError: LocalizedError {
        case sessionInitFailed(String)
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .sessionInitFailed(let preset):
                return "書き出しセッションを初期化できませんでした（プリセット: \(preset)）"
            case .exportFailed(let message):
                return "書き出しに失敗しました: \(message)"
            }
        }
    }

    // MARK: continuation の 1 回だけ再開ガード（private 入れ子）

    private final class OnceContinuation {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>? = nil

        init(_ continuation: CheckedContinuation<Void, Error>) {
            self.continuation = continuation
        }

        func succeed() {
            lock.lock()
            defer { lock.unlock() }
            guard let pending: CheckedContinuation<Void, Error> = continuation else { return }
            continuation = nil
            pending.resume()
        }

        func fail(_ error: Error) {
            lock.lock()
            defer { lock.unlock() }
            guard let pending: CheckedContinuation<Void, Error> = continuation else { return }
            continuation = nil
            pending.resume(throwing: error)
        }
    }

    // MARK: 公開 API（design.md §6 契約どおり・シグネチャ変更禁止）

    /// 元媒体＋指定解像度で MP4 書き出し。プリセットは resolution とコーデックから選定。
    func export(document: TimelineDocument, media: [MediaItem], codec: Codec,
                to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {

        // 元媒体（useProxies: false）で Composition を作る（async 文脈からの同期呼び）
        let builder = CompositionBuilder()
        let result = try builder.makeComposition(document: document, media: media, useProxies: false)

        // プリセット選定（design.md §7.7 どおり）
        let presetName: String
        switch (document.resolution, codec) {
        case (.fullHD, .h264):
            presetName = AVAssetExportPreset1920x1080
        case (.fullHD, .hevc):
            presetName = AVAssetExportPresetHEVC1920x1080
        case (.original, .h264):
            presetName = AVAssetExportPresetHighestQuality
        case (.original, .hevc):
            presetName = AVAssetExportPresetHEVCBestQuality
        }

        guard let session: AVAssetExportSession = AVAssetExportSession(asset: result.composition,
                                                                       presetName: presetName) else {
            throw ExportError.sessionInitFailed(presetName)
        }
        session.outputFileType = .mp4
        session.outputURL = url
        session.videoComposition = result.videoComposition
        session.audioMix = result.audioMix

        // 書き出し先に既存ファイルがあれば先に削除（エラー無視）
        try? FileManager.default.removeItem(at: url)

        // 進捗ポーリング: 100ms ごとに session.progress（Float 0〜1・旧 API・警告許容）を通知。
        // 書き出しが完了系 status（.completed / .failed / .cancelled）になったら止める。
        let pollingTask = Task<Void, Never> {
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 100_000_000) // 100ms
                } catch {
                    break // Task キャンセル時
                }
                let value: Float = session.progress
                if value.isFinite {
                    let clamped: Float = min(max(value, 0.0), 1.0)
                    progress(Double(clamped))
                }
                let status: AVAssetExportSession.Status = session.status
                if status == .completed || status == .failed || status == .cancelled {
                    break
                }
            }
        }
        defer { pollingTask.cancel() }

        // 完了待ち（continuation は 1 回だけ再開するよう OnceContinuation でガード）
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = OnceContinuation(continuation)
            session.exportAsynchronously {
                let status: AVAssetExportSession.Status = session.status
                switch status {
                case .completed:
                    once.succeed()
                case .cancelled:
                    once.fail(ExportError.exportFailed("書き出しがキャンセルされました"))
                default:
                    let message: String = session.error?.localizedDescription
                        ?? "不明なエラー（status: \(status.rawValue)）"
                    once.fail(ExportError.exportFailed(message))
                }
            }
        }

        // TODO(フェーズ2): 書き出しのキャンセル対応（session.cancelExport + UI 連携）
    }
}
