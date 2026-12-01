import AVFoundation
import CryptoKit
import Foundation

/// 720p H.264 プロキシ生成サービス（design.md §6・§7.2）。
/// プロキシは時間軸（秒）が元と同一のため、解析結果は秒で保持してよい（research.md §3）。
final class ProxyService: Sendable {

    /// 720p 相当の H.264 プロキシを生成して返す。既存があればスキップ。
    /// 呼び出し側が item.proxyURL を更新する（本メソッドは MediaItem を変更しない）。
    func makeProxy(for item: MediaItem) async throws -> URL {
        // 保存先フォルダを確実に作る（macOS は Application Support 配下を自動作成しない）
        let directory: URL = ProxyService.proxyDirectory()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            throw ProxyError.directoryCreationFailed(directory.path, error.localizedDescription)
        }

        let destination: URL = directory.appendingPathComponent(ProxyService.proxyFileName(for: item.sourceURL))

        // 同名ファイル（同一 名前＋サイズ＋mtime）が既にあれば生成をスキップして再利用
        if FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }

        // エクスポート先に既存ファイルがあると失敗するため、事前に削除（無ければエラーは無視）
        try? FileManager.default.removeItem(at: destination)

        let asset = AVURLAsset(url: item.sourceURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) else {
            throw ProxyError.sessionUnavailable(item.fileName)
        }
        session.outputFileType = .mp4
        session.outputURL = destination

        // 旧 API（exportAsynchronously）を withCheckedThrowingContinuation で async 化
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            session.exportAsynchronously {
                if session.status == .completed {
                    continuation.resume()
                    return
                }
                let statusText: String = ProxyService.statusDescription(session.status)
                let errorText: String
                if let exportError = session.error {
                    errorText = exportError.localizedDescription
                } else {
                    errorText = "詳細不明"
                }
                continuation.resume(throwing: ProxyError.exportFailed(statusText, errorText))
            }
        }

        return destination
    }

    /// プロキシ保存ルート: ~/Library/Application Support/HighlightStudio/Proxies/
    static func proxyDirectory() -> URL {
        let applicationSupport: URL
        let candidateURLs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        if let first = candidateURLs.first {
            applicationSupport = first
        } else {
            // userDomainMask が空になることは通常ないが、ホームディレクトリ基準でフォールバック
            applicationSupport = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
        }
        return applicationSupport
            .appendingPathComponent("HighlightStudio", isDirectory: true)
            .appendingPathComponent("Proxies", isDirectory: true)
    }

    /// プロキシファイル名: <元ファイル名(拡張子除く)>_<size>_<mtimeHash>.mp4
    /// mtimeHash は mtime の timeIntervalSince1970 文字列を Insecure.MD5 にかけた先頭 8 桁の 16 進。
    static func proxyFileName(for sourceURL: URL) -> String {
        let baseName: String = sourceURL.deletingPathExtension().lastPathComponent
        let sanitizedBase: String = baseName.isEmpty ? "media" : baseName

        var sizeBytes: Int = 0
        var mtimeInterval: Double = 0
        if let attributes = try? FileManager.default.attributesOfItem(atPath: sourceURL.path) {
            if let sizeValue = attributes[.size] as? NSNumber {
                sizeBytes = sizeValue.intValue
            }
            if let modificationDate = attributes[.modificationDate] as? Date {
                mtimeInterval = modificationDate.timeIntervalSince1970
            }
        }

        let mtimeKey: String = String(mtimeInterval)
        let digest = Insecure.MD5.hash(data: Data(mtimeKey.utf8))
        let hexString: String = digest.map { String(format: "%02x", $0) }.joined()
        let hash8: String = String(hexString.prefix(8))

        return "\(sanitizedBase)_\(sizeBytes)_\(hash8).mp4"
    }

    /// AVAssetExportSession.Status の人間可読名（エラーメッセージ用）。
    private static func statusDescription(_ status: AVAssetExportSession.Status) -> String {
        switch status {
        case .unknown: return "unknown"
        case .waiting: return "waiting"
        case .exporting: return "exporting"
        case .completed: return "completed"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        @unknown default: return "unknownStatus"
        }
    }
}

/// ProxyService 内部エラー（UI にそのまま出せる日本語メッセージ）。
private enum ProxyError: LocalizedError {
    case directoryCreationFailed(String, String)
    case sessionUnavailable(String)
    case exportFailed(String, String)

    var errorDescription: String? {
        switch self {
        case .directoryCreationFailed(let path, let detail):
            return "プロキシ保存フォルダを作成できませんでした: \(path)（\(detail)）"
        case .sessionUnavailable(let fileName):
            return "プロキシ生成セッションを作成できませんでした: \(fileName)（未対応形式の可能性があります）"
        case .exportFailed(let status, let detail):
            return "プロキシ生成に失敗しました（status: \(status), error: \(detail)）"
        }
    }
}
