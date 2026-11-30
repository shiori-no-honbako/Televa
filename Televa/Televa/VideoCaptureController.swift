@preconcurrency import AVFoundation
import CoreImage
import Foundation
import UIKit
#if canImport(VLCKit)
@preconcurrency import VLCKit
#endif

private enum VideoCaptureFailure: Error { case frameUnavailable }

private struct EncodedCapture: Sendable {
    let fileName: String
    let jpeg: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let isCaption: Bool
}

/// 映像フレームと字幕・文字スーパーだけを合成して撮影する。
/// 映像データそのものから1コマを得るため、画面の写しは使わず、
/// 実況コメントや操作表示は合成しない。撮影で再生は止めない。
/// 撮った物は必ず端末内のキャプチャ置き場へ残し、保存先の設定
/// (capture_save_mode) がサーバーへ送る指定のときは、同じ JPEG を
/// サーバーへも送る。写真ライブラリへの保存は、キャプチャページ
/// からの書き出しで行う (撮影時の保存先にはしない)。
/// VLC のスナップショットには時刻印が無いため、字幕は取得要求
/// 時点のもの (近似) になる。
@MainActor
final class VideoCaptureController {
    /// 撮影の材料一式。画面側が、撮影の瞬間の状態で用意する。
    struct Request {
        /// AVPlayer 経路のときの再生中の項目 (VLCKit 経路では nil)。
        var playerItem: AVPlayerItem?
        /// 字幕の絵 (表示がオフ・無いときは nil)。
        var caption: UIImage?
        /// 文字スーパーの絵 (同上)。
        var superimpose: UIImage?
        /// JPEG の EXIF へ入れる番組情報。
        var metadata: CaptureMetadata
        /// 撮影した日時。
        var capturedAt: Date
        /// 局名 (端末内の控えの表示用)。
        var channelName: String
        /// 元の録画の ID (録画の撮影だけ)。
        var videoID: Int?
        /// 録画ファイルの先頭から数えた再生位置 (秒)。
        /// 「この場面から再生」で使う。
        var filePosition: Double
        /// 撮影の途中で画面や再生が変わっていないかの確認。
        /// false になったら、結果は捨てる (保存もしない)。
        var isCurrent: () -> Bool
#if canImport(VLCKit)
        /// VLCKit 経路のときのプレイヤー (AVPlayer 経路では nil)。
        var vlcPlayer: VLCMediaPlayer? = nil
#endif
    }

    private var captureTask: Task<Void, Never>?
    private var generation = 0
    /// 保存・送信が始まった後は取り消せない (送った事実を
    /// 取り消し扱いにしないため)。完了まで次の撮影を受け付けない。
    private var isFinishing = false
    private(set) var isCapturing = false
    var onStateChanged: (() -> Void)?
    var onError: ((String) -> Void)?
    var onResult: ((String) -> Void)?

    func cancel() {
        guard !isFinishing else { return }
        generation += 1
        captureTask?.cancel()
        captureTask = nil
        isCapturing = false
        onStateChanged?()
    }

    func capture(_ request: Request) {
        guard !isCapturing, request.isCurrent() else { return }
#if canImport(VLCKit)
        let hasSource = request.vlcPlayer != nil || request.playerItem != nil
#else
        let hasSource = request.playerItem != nil
#endif
        guard hasSource else {
            onError?("映像を取得できる再生状態ではありません。")
            return
        }
        generation += 1
        let token = generation
        let settings = SyncedSettingsStore.shared.current
        let captionMode = settings.captureCaptionMode
        let crop = SettingsStore.shared.lshapedScreenCrop
        let uploadsToServer = settings.captureSaveMode.uploadsToServer
        // 送信の宛先が撮影の途中で変わっていないかの確認材料
        // (接続先・ログインが切り替わったら、その送信はしない)。
        let authGeneration = SettingsStore.shared.authGeneration
        let baseURLString = SettingsStore.shared.baseURL?.absoluteString
        isCapturing = true
        onStateChanged?()
        captureTask = Task { [weak self] in
            guard let self else { return }
            var output: AVPlayerItemVideoOutput?
            var temporaryDirectory: URL?
            defer {
                if let output { request.playerItem?.remove(output) }
                if let temporaryDirectory {
                    try? FileManager.default.removeItem(at: temporaryDirectory)
                }
                // cancel → 次の要求の順で進んでも、古い処理が新しい
                // 状態を消さない。
                if self.generation == token {
                    self.isFinishing = false
                    self.captureTask = nil
                    self.isCapturing = false
                    self.onStateChanged?()
                }
            }
            do {
                try Task.checkCancellation()
                guard self.generation == token, request.isCurrent() else { return }
                let frame: UIImage
#if canImport(VLCKit)
                if let vlcPlayer = request.vlcPlayer {
                    let directory = FileManager.default.temporaryDirectory
                        .appendingPathComponent(
                            "KonomiTV-Capture-\(UUID().uuidString)", isDirectory: true)
                    temporaryDirectory = directory
                    try FileManager.default.createDirectory(
                        at: directory, withIntermediateDirectories: true)
                    let file = directory.appendingPathComponent("frame.png")
                    // Objective-C の境界で NSException を捕捉する。
                    // 失敗しても通常再生は止めない。
                    // 取り出しは、呼んだ側の処理の中で同期して行われ、
                    // 次の1コマを最大0.5秒待つうえ、書き出しもその場で
                    // 行われる。メイン側で行うと画面が一瞬固まるため、
                    // 裏のスレッドへ移す (再生部品の呼び出し自体は、
                    // 呼ぶスレッドを問わない)。
                    let saved = await Task.detached(priority: .userInitiated) {
                        NativeVideoSnapshot.save(player: vlcPlayer, path: file.path)
                    }.value
                    guard saved else {
                        throw VideoCaptureFailure.frameUnavailable
                    }
                    var captured: UIImage?
                    for _ in 0..<40 {
                        try Task.checkCancellation()
                        guard self.generation == token, request.isCurrent() else { return }
                        captured = await Task.detached(priority: .userInitiated) {
                            autoreleasepool { UIImage(contentsOfFile: file.path) }
                        }.value
                        if captured != nil { break }
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    guard let captured else { throw VideoCaptureFailure.frameUnavailable }
                    frame = captured
                } else if let playerItem = request.playerItem {
                    frame = try await Self.grabFrame(
                        from: playerItem, output: &output,
                        isValid: { [weak self] in
                            guard let self else { return false }
                            return self.generation == token && request.isCurrent()
                        })
                } else { throw VideoCaptureFailure.frameUnavailable }
#else
                if let playerItem = request.playerItem {
                    frame = try await Self.grabFrame(
                        from: playerItem, output: &output,
                        isValid: { [weak self] in
                            guard let self else { return false }
                            return self.generation == token && request.isCurrent()
                        })
                } else { throw VideoCaptureFailure.frameUnavailable }
#endif

                // フレーム取得後に AV 出力を残す理由はない。保存・送信を
                // 待つ間の余分な出力を止める。
                if let activeOutput = output {
                    request.playerItem?.remove(activeOutput)
                    output = nil
                }
                try Task.checkCancellation()
                guard self.generation == token, request.isCurrent() else { return }
                let software = "Televa version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")"
                let metadata = request.metadata
                let capturedAt = request.capturedAt
                let caption = request.caption
                let superimpose = request.superimpose
                let captures = try await Task.detached(priority: .userInitiated) {
                    try autoreleasepool { () -> [EncodedCapture] in
                        let images = Self.compose(
                            frame: frame, caption: caption, superimpose: superimpose,
                            captionMode: captionMode, crop: crop)
                        let formatter = DateFormatter()
                        formatter.locale = Locale(identifier: "en_US_POSIX")
                        formatter.dateFormat = "yyyyMMdd-HHmmss"
                        let baseName = "Capture_" + formatter.string(from: capturedAt)
                        return try images.map { image, hasCaption in
                            guard let jpeg = image.jpegData(compressionQuality: 0.99) else {
                                throw VideoCaptureFailure.frameUnavailable
                            }
                            var information = metadata
                            information.is_caption_composited = hasCaption
                            let encoded = try CaptureJPEG.encode(
                                jpeg, metadata: information,
                                capturedAt: capturedAt, software: software)
                            let pixels = image.cgImage
                            return EncodedCapture(
                                fileName: baseName + (hasCaption ? "_caption" : "") + ".jpg",
                                jpeg: encoded,
                                pixelWidth: pixels?.width ?? Int(image.size.width),
                                pixelHeight: pixels?.height ?? Int(image.size.height),
                                isCaption: hasCaption)
                        }
                    }
                }.value
                try Task.checkCancellation()
                guard self.generation == token, request.isCurrent() else { return }
                guard !captures.isEmpty else { throw VideoCaptureFailure.frameUnavailable }
                // 元フレームは JPEG へ変換済み。一時画像を保存・送信の
                // 完了まで残さない。
                if let directory = temporaryDirectory {
                    try? FileManager.default.removeItem(at: directory)
                    temporaryDirectory = nil
                }
                self.isFinishing = true

                // まず端末内へ必ず残す。
                var saved: [(recordID: String, uploadName: String, jpeg: Data)] = []
                for capture in captures {
                    var variantMetadata = request.metadata
                    variantMetadata.is_caption_composited = capture.isCaption
                    if let record = CaptureLibraryStore.shared.add(
                        jpeg: capture.jpeg, desiredFileName: capture.fileName,
                        metadata: variantMetadata, capturedAt: capturedAt,
                        channelName: request.channelName, videoID: request.videoID,
                        filePosition: request.filePosition,
                        pixelWidth: capture.pixelWidth, pixelHeight: capture.pixelHeight) {
                        saved.append((record.id, capture.fileName, capture.jpeg))
                    }
                }
                guard !saved.isEmpty else { throw VideoCaptureFailure.frameUnavailable }

                // 保存先の設定がサーバーへ送る指定なら、同じ JPEG を
                // サーバーへも送る。送れなくても端末内の分は残る。
                var uploadFailed = false
                if uploadsToServer {
                    for entry in saved {
                        guard SettingsStore.shared.authGeneration == authGeneration,
                              SettingsStore.shared.baseURL?.absoluteString == baseURLString
                        else {
                            uploadFailed = true
                            break
                        }
                        do {
                            try await APIClient.shared.uploadCapture(
                                jpeg: entry.jpeg, fileName: entry.uploadName)
                            CaptureLibraryStore.shared.markUploaded(id: entry.recordID)
                        } catch {
                            uploadFailed = true
                        }
                    }
                }
                // 保存済みの事実を、途中のシークなどを理由に
                // 取消扱いしない。
                let countText = saved.count > 1 ? "\(saved.count)枚のキャプチャ" : "キャプチャ"
                if !uploadsToServer {
                    self.onResult?("\(countText)を保存しました")
                } else if uploadFailed {
                    self.onResult?("\(countText)を保存しました（サーバーへの送信は失敗しました）")
                } else {
                    self.onResult?("\(countText)を保存し、サーバーにも送りました")
                }
            } catch CaptureJPEG.Failure.metadataTooLarge {
                guard self.generation == token, request.isCurrent() else { return }
                self.onError?("番組情報がJPEGのメタデータ上限を超えたため、保存できませんでした。")
            } catch is CancellationError {
                // 画面・画質・シークの変更による取り消しを、失敗として
                // 表示しない。
            } catch {
                guard self.generation == token, request.isCurrent() else { return }
                self.onError?("映像をキャプチャできませんでした。映像の表示後にもう一度お試しください。")
            }
        }
    }

    /// AVPlayer の再生中の項目へ映像出力を一時的に付け、1コマを得る。
    /// 取得のために通常の描画は止めない。出力は要求中だけ追加する。
    private static func grabFrame(
        from playerItem: AVPlayerItem, output: inout AVPlayerItemVideoOutput?,
        isValid: @escaping () -> Bool
    ) async throws -> UIImage {
        let videoOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        videoOutput.suppressesPlayerRendering = false
        output = videoOutput
        playerItem.add(videoOutput)
        var captured: UIImage?
        for _ in 0..<40 {
            try Task.checkCancellation()
            guard isValid() else { throw CancellationError() }
            let time = playerItem.currentTime()
            captured = await Task.detached(priority: .userInitiated) {
                autoreleasepool { () -> UIImage? in
                    guard let buffer = videoOutput.copyPixelBuffer(
                        forItemTime: time, itemTimeForDisplay: nil) else { return nil }
                    let source = CIImage(cvPixelBuffer: buffer)
                    let context = CIContext(options: [.cacheIntermediates: false])
                    guard let image = context.createCGImage(source, from: source.extent)
                    else { return nil }
                    return UIImage(cgImage: image)
                }
            }.value
            if captured != nil { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard let captured else { throw VideoCaptureFailure.frameUnavailable }
        return captured
    }

    private nonisolated static func compose(
        frame: UIImage, caption: UIImage?, superimpose: UIImage?,
        captionMode: CaptureCaptionMode, crop: LShapedScreenCropValues
    ) -> [(UIImage, Bool)] {
        guard let pixels = frame.cgImage, pixels.width > 0, pixels.height > 0 else { return [] }
        let size = CGSize(width: pixels.width, height: pixels.height)
        let destination = CGRect(origin: .zero, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let visibleCaption = caption.flatMap { image in
            image.size.width.isFinite && image.size.height.isFinite
                && image.size.width > 0 && image.size.height > 0 ? image : nil
        }
        func image(includeCaption: Bool) -> UIImage {
            renderer.image { _ in
                UIImage(cgImage: pixels).draw(in: destination)
                // Web 版と同じく、文字スーパーはどの字幕モードでも
                // 合成し、その後に字幕を重ねる。
                if let superimpose, superimpose.size.width > 0, superimpose.size.height > 0 {
                    superimpose.draw(
                        in: AVMakeRect(aspectRatio: superimpose.size, insideRect: destination))
                }
                if includeCaption, let visibleCaption {
                    visibleCaption.draw(
                        in: AVMakeRect(aspectRatio: visibleCaption.size, insideRect: destination))
                }
            }
        }
        return captionMode.captionVariants(hasCaption: visibleCaption != nil).map {
            (applyCrop(image(includeCaption: $0), crop: crop), $0)
        }
    }

    /// L字画面のクロップを撮影画像へ反映する (Web 版の
    /// CaptureManager.cropImageForLShapedScreen と同じ扱い)。
    /// 映像と字幕・文字スーパーを合成した後の画像へ掛けるため、
    /// 字幕と文字スーパーの位置も映像と一緒に切り取られる。
    /// 切り取り範囲を元の寸法へ広げて返すため、画像の寸法は
    /// 元のままになる (Web 版と同じ)。
    private nonisolated static func applyCrop(
        _ image: UIImage, crop: LShapedScreenCropValues
    ) -> UIImage {
        guard crop.enabled, let pixels = image.cgImage,
              pixels.width > 0, pixels.height > 0 else { return image }
        let rect = crop.captureCropRect(pixelWidth: pixels.width, pixelHeight: pixels.height)
        guard rect.width < CGFloat(pixels.width) || rect.height < CGFloat(pixels.height),
              let cropped = pixels.cropping(to: rect) else { return image }
        let size = CGSize(width: pixels.width, height: pixels.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
