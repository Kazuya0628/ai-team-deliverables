//
//  HighlightCompositor.swift
//  HighlightStudio — Engine/Compositor
//
//  カスタムビデオコンポジタ（AVVideoCompositing 実装）。
//  design.md §6/§7.6 + research.md §7 に忠実に実装。
//  - オーバーラップ区間（isTransition == true の instruction）は 2 フレームを CIDissolveTransition で合成
//  - titleText を持つ solo 区間は NSAttributedString → CGContext → CIImage を下 1/4 中央に重畳
//  - CIContext は 1 個だけ遅延生成して使い回す（NSLock で生成競合を守る）
//  - 全 request で必ず finish(withComposedVideoFrame:) / finishFailed(withError:) を呼ぶ
//    （finish 呼び忘れによるデッドロック防止の鉄則。cancelAllPending はフラグ管理しない）
//

import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Metal
import AppKit

// MARK: - Instruction（テロップ情報を運ぶ・internal・CompositionBuilder から参照される）

/// テロップ情報を運ぶ video composition instruction。
/// AVMutableVideoCompositionInstruction をサブクラスしても AVVideoComposition は動作する（標準的な手法）。
final class HighlightInstruction: AVMutableVideoCompositionInstruction {
    /// solo 区間で重ねるテロップ（nil 可。遷移区間は CompositionBuilder が nil を設定する）
    var titleText: String? = nil
    /// 2 フレームのディゾルブ区間か
    var isTransition: Bool = false
}

// MARK: - Compositor

/// AVVideoCompositing 実装。オーバーラップ区間で CIDissolveTransition、
/// titleText があるクリップへ NSAttributedString→CIImage を重畳（design.md §6 契約どおり）。
final class HighlightCompositor: NSObject, AVVideoCompositing {

    // MARK: プロトコル要件（ピクセルバッファ属性）

    var sourcePixelBufferAttributes: [String: Any]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [
            kCVPixelFormatType_32BGRA,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
    ]

    var requiredPixelBufferAttributesForRenderContext: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]
    ]

    // MARK: 状態

    /// renderContextChanged で受け取り保持するだけ（以降の newPixelBuffer に使用）
    private var renderContext: AVVideoCompositionRenderContext? = nil

    /// CIContext の遅延一意生成（生成競合を NSLock で守る）
    private let ciContextLock = NSLock()
    private var ciContextStorage: CIContext? = nil

    /// テキスト画像のキャッシュ（キー = 文字列＋canvas幅。NSLock 保護）
    private let textCacheLock = NSLock()
    private var textImageCache: [String: CIImage] = [:]

    // MARK: エラー生成（finishFailed 専用）

    private static func compositorError(_ message: String) -> NSError {
        NSError(domain: "HighlightStudio.HighlightCompositor",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    // MARK: AVVideoCompositing

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        renderContext = newRenderContext
    }

    func startRequest(_ asyncVideoCompositionRequest: AVAsynchronousVideoCompositionRequest) {
        let request: AVAsynchronousVideoCompositionRequest = asyncVideoCompositionRequest

        // 出力バッファ確保。ここだけが finishFailed を使う場所（仕様どおり）
        guard let outputBuffer: CVPixelBuffer = renderContext?.newPixelBuffer() else {
            request.finishFailed(withError: HighlightCompositor.compositorError("出力ピクセルバッファを確保できませんでした"))
            return
        }

        let canvasWidth: Int = CVPixelBufferGetWidth(outputBuffer)
        let canvasHeight: Int = CVPixelBufferGetHeight(outputBuffer)
        let canvasRect: CGRect = CGRect(x: 0, y: 0,
                                        width: CGFloat(canvasWidth),
                                        height: CGFloat(canvasHeight))

        // instruction が取れない場合も黒で必ず finish
        guard let instruction: AVVideoCompositionInstruction = request.videoCompositionInstruction else {
            renderBlack(into: outputBuffer)
            request.finish(withComposedVideoFrame: outputBuffer)
            return
        }

        let highlight: HighlightInstruction? = instruction as? HighlightInstruction
        let isTransition: Bool = highlight?.isTransition ?? false

        // layerInstructions のトラックID順にソースフレームを取得
        let layerInstructions: [AVVideoCompositionLayerInstruction] = instruction.layerInstructions ?? []
        var frames: [CVPixelBuffer] = []
        for layerInstruction in layerInstructions {
            let trackID: Int32 = layerInstruction.trackID
            if let frame: CVPixelBuffer = request.sourceFrame(byTrackID: trackID) {
                frames.append(frame)
            }
        }

        // フレームが 1 本も取れない → 黒フレームを newPixelBuffer() で作って必ず finish
        guard !frames.isEmpty else {
            renderBlack(into: outputBuffer)
            request.finish(withComposedVideoFrame: outputBuffer)
            return
        }

        var composed: CIImage? = nil

        if frames.count == 1 || !isTransition {
            // solo: canvas へ aspect fill（拡大率 = max(cw/iw, ch/ih)、中心合わせ）
            let source = CIImage(cvPixelBuffer: frames[0])
            composed = aspectFill(source, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
        } else {
            // transition: 前側（frames[0]）/ 後側（frames[1]）をディゾルブ
            let frontImage = aspectFill(CIImage(cvPixelBuffer: frames[0]),
                                        canvasWidth: canvasWidth, canvasHeight: canvasHeight)
            let backImage = aspectFill(CIImage(cvPixelBuffer: frames[1]),
                                       canvasWidth: canvasWidth, canvasHeight: canvasHeight)
            let progress: Double = transitionProgress(request: request, instruction: instruction)
            if let filter: CIFilter = CIFilter(name: "CIDissolveTransition") {
                // CIFilter の setValue は文字列キー定数で書く（安定）
                filter.setValue(backImage, forKey: kCIInputImageKey)       // 後側クリップ（仕様どおり）
                filter.setValue(frontImage, forKey: "inputTargetImage")    // 前側クリップ
                filter.setValue(progress, forKey: kCIInputTimeKey)         // 経過割合 0...1
                composed = filter.outputImage?.cropped(to: canvasRect)
            } else {
                // フィルタ生成不能時は前側フレームで代替（黒にせず必ず finish できる形）
                composed = frontImage
            }
        }

        // テロップ（solo 区間のみ。CompositionBuilder が遷移区間には titleText を設定しない）
        if let titleText: String = highlight?.titleText, !titleText.isEmpty, let base: CIImage = composed {
            if let titleImage: CIImage = titleImage(for: titleText, canvasWidth: canvasWidth) {
                composed = overlayTitle(titleImage, on: base,
                                        canvasWidth: canvasWidth, canvasHeight: canvasHeight)
            }
        }

        guard let finalImage: CIImage = composed else {
            renderBlack(into: outputBuffer)
            request.finish(withComposedVideoFrame: outputBuffer)
            return
        }

        // extent を canvas サイズに揃えてから出力バッファへ描画
        sharedCIContext().render(finalImage.cropped(to: canvasRect), to: outputBuffer)
        request.finish(withComposedVideoFrame: outputBuffer)
    }

    func cancelAllPendingVideoCompositionRequests() {
        // キャンセルは AVFoundation 側に任せる（フラグ管理はしない）。
        // この実装は全 request で必ず finish(...) / finishFailed(...) を呼ぶためデッドロックしない。
    }

    // MARK: CIContext（遅延一意生成）

    private func sharedCIContext() -> CIContext {
        ciContextLock.lock()
        defer { ciContextLock.unlock() }
        if let existing: CIContext = ciContextStorage {
            return existing
        }
        let newContext: CIContext
        if let device: MTLDevice = MTLCreateSystemDefaultDevice() {
            newContext = CIContext(mtlDevice: device)
        } else {
            newContext = CIContext() // Metal デバイスが取れない環境向けフォールバック
        }
        ciContextStorage = newContext
        return newContext
    }

    // MARK: 合成ヘルパー

    /// canvas へ aspect fill（拡大率 = max(cw/iw, ch/ih)、中心合わせ・はみ出しはクロップ）
    private func aspectFill(_ image: CIImage, canvasWidth: Int, canvasHeight: Int) -> CIImage {
        let canvasRect: CGRect = CGRect(x: 0, y: 0,
                                        width: CGFloat(canvasWidth),
                                        height: CGFloat(canvasHeight))
        let imageSize = image.extent.size
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CIImage(color: CIColor(red: 0.0, green: 0.0, blue: 0.0)).cropped(to: canvasRect)
        }
        let scale: CGFloat = max(CGFloat(canvasWidth) / imageSize.width,
                                 CGFloat(canvasHeight) / imageSize.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledExtent = scaled.extent
        let translationX: CGFloat = (CGFloat(canvasWidth) - scaledExtent.width) / 2.0 - scaledExtent.origin.x
        let translationY: CGFloat = (CGFloat(canvasHeight) - scaledExtent.height) / 2.0 - scaledExtent.origin.y
        return scaled.transformed(by: CGAffineTransform(translationX: translationX, y: translationY))
            .cropped(to: canvasRect)
    }

    /// 遷移の経過割合（0...1 にクランプ）。CMTime の invalid/NaN に備える
    private func transitionProgress(request: AVAsynchronousVideoCompositionRequest,
                                    instruction: AVVideoCompositionInstruction) -> Double {
        let range: CMTimeRange = instruction.timeRange
        let durationSeconds: Double = CMTimeGetSeconds(range.duration)
        let elapsedSeconds: Double = CMTimeGetSeconds(CMTimeSubtract(request.compositionTime, range.start))
        guard durationSeconds.isFinite, durationSeconds > 0,
              elapsedSeconds.isFinite, range.isValid else {
            return 0.0
        }
        if durationSeconds.isNaN || elapsedSeconds.isNaN { return 0.0 }
        let progress: Double = elapsedSeconds / durationSeconds
        if progress.isNaN { return 0.0 }
        return min(max(progress, 0.0), 1.0)
    }

    /// 黒フレーム描画（フレームなし・instruction なしの防御経路）
    private func renderBlack(into pixelBuffer: CVPixelBuffer) {
        let rect: CGRect = CGRect(x: 0, y: 0,
                                  width: CGFloat(CVPixelBufferGetWidth(pixelBuffer)),
                                  height: CGFloat(CVPixelBufferGetHeight(pixelBuffer)))
        let black = CIImage(color: CIColor(red: 0.0, green: 0.0, blue: 0.0)).cropped(to: rect)
        sharedCIContext().render(black, to: pixelBuffer)
    }

    /// 白文字＋黒縁のテロップ画像を 1 回だけ描画してキャッシュする（フレームごとの再描画をしない）
    private func titleImage(for text: String, canvasWidth: Int) -> CIImage? {
        let cacheKey: String = "\(text)#\(canvasWidth)"

        textCacheLock.lock()
        if let cached: CIImage = textImageCache[cacheKey] {
            textCacheLock.unlock()
            return cached
        }
        textCacheLock.unlock()

        // フォントはシステム bold、サイズは canvas 幅の 1/16 程度
        let fontSize: CGFloat = max(12.0, CGFloat(canvasWidth) / 16.0)
        let font: NSFont = NSFont.boldSystemFont(ofSize: fontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .strokeColor: NSColor.black,
            .strokeWidth: -fontSize / 12.0 // 負値で「塗り＋縁取り」
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let textSize: NSSize = attributed.size()
        let padding: CGFloat = fontSize * 0.5
        let bitmapWidth: Int = max(2, Int(ceil(textSize.width + padding * 2.0)))
        let bitmapHeight: Int = max(2, Int(ceil(textSize.height + padding * 2.0)))

        // CGBitmapContext（premultipliedFirst | byteOrder32Little）。makeImage は guard で防御
        guard let context: CGContext = CGContext(data: nil,
                                                 width: bitmapWidth,
                                                 height: bitmapHeight,
                                                 bitsPerComponent: 8,
                                                 bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: CGFloat(bitmapWidth), height: CGFloat(bitmapHeight)))

        let graphicsContext: NSGraphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        let textRect: NSRect = NSRect(x: padding, y: padding,
                                      width: textSize.width, height: textSize.height)
        attributed.draw(in: textRect)
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage: CGImage = context.makeImage() else { return nil }
        let image = CIImage(cgImage: cgImage)

        textCacheLock.lock()
        textImageCache[cacheKey] = image
        textCacheLock.unlock()
        return image
    }

    /// テロップを下 1/4 の中央へ配置して sourceOver 合成（CIImage 座標は左下原点）
    private func overlayTitle(_ title: CIImage, on base: CIImage,
                              canvasWidth: Int, canvasHeight: Int) -> CIImage {
        let titleSize = title.extent.size
        guard titleSize.width > 0, titleSize.height > 0 else { return base }
        let centerX: CGFloat = (CGFloat(canvasWidth) - titleSize.width) / 2.0
        let bottomBandHeight: CGFloat = CGFloat(canvasHeight) / 4.0
        let centerY: CGFloat = max(0.0, bottomBandHeight / 2.0 - titleSize.height / 2.0)
        let moved = title.transformed(by: CGAffineTransform(translationX: centerX, y: centerY))
        return moved.composited(over: base)
    }
}
