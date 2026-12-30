import AVFoundation
import Foundation
import Speech
import UIKit
import WebKit

/// v0.6.0: キーボード拡張の中で WKWebView の getUserMedia を使ってマイク音声を取り出し、
/// SFSpeechAudioBufferRecognitionRequest（オンデバイス認識だけ）へ流し込む音声入力マネージャ。
///
/// - v0.5.0-exp2 の切り分けは維持: 拡張側（.appex）では SFSpeechRecognizer.authorizationStatus() が
///   .notDetermined、AVAudioSession.recordPermission が .undetermined を返すケースがあるため、
///   事前の許可ガードで打ち切らずに recognitionTask と getUserMedia を実際に走らせ、返ってきたエラーを
///   そのまま出す。開始時の speechAuth / mic の生値は startDiagnostics に残す（dictationStatus へ保存される）。
///
/// - v0.6.0 ① 準備中の短縮: WKWebView は初回のマイクボタン押下時（start）だけ遅延生成する。
///   録音停止（手動 stop / 無音自動停止）時は JS の window.__mokoStop() で track.stop() と
///   AudioContext.close() を即座に実行してマイクを確実にオフにしつつ、読み込んだままの待機 WKWebView は
///   キーボードが開いている間だけ再利用する（次回のマイク押下時は window.__mokoStart() だけ呼んで即録音開始）。
///   cancel()・画面非表示（viewWillDisappear）・didReceiveMemoryWarning・エラー時は
///   teardownWebView() で完全破棄してメモリリーク・常駐を防ぐ。
/// - v0.6.0 ② 話し終わり自動オフ: 認識テキスト（lastText）が非空になり内容が更新されるたびに
///   2.0 秒（silenceStopDelay）の自動停止タイマーをリセットし、2.0 秒間更新がなければ自動で stop()。
///   一度も発話テキストが出ない場合は 5.0 秒（noSpeechTimeout）で自動 stop() して待機に戻す。
///   result.isFinal == true が来た場合も即座にマイクを停止して確定・idle へ戻す。
/// - 通常のキー入力（hitTest / touchesBegan）には一切関与しない。
/// - JS 側で 16kHz モノラル Int16 PCM に変換し、100ms（1600 サンプル）ごとの base64 チャンクを
///   WKScriptMessageHandler 経由で受け取る（21ms 連投はしない）。
/// - 認識は requiresOnDeviceRecognition = true 固定。オンデバイス非対応ならサーバーへは送らず失敗する。
/// - マイク押下から 5 秒以内に録音が始まらなければタイムアウトして WebView を破棄する。
/// - native→JS へ 1 秒ごとに ping を送り、途絶えたら JS 側が track.stop() と AudioContext.close() を実行する。
/// - 公開 API のみ（WebKit / Speech / AVFoundation）。スリープ抑止や隠し動画ループは使わない。
final class DictationManager: NSObject {
    static let sampleRate: Double = 16_000
    /// 100ms 分のサンプル数（16kHz モノラル Int16）。
    static let chunkSamples = 1600
    /// マイク押下から録音開始（JS の started）までの待ち時間上限（v0.6.0: 2.0 → 5.0 秒）。
    static let startTimeout: TimeInterval = 5.0
    /// v0.6.0: 認識テキストの更新が止まってから自動で stop() するまでの無音時間（秒）。
    static let silenceStopDelay: TimeInterval = 2.0
    /// v0.6.0: 録音開始後に一度も発話テキストが出ないときの自動 stop() までの時間（秒）。
    static let noSpeechTimeout: TimeInterval = 5.0
    /// 停止操作から最終結果を待つ上限。
    static let finishTimeout: TimeInterval = 1.5
    /// native→JS の ping 間隔（秒）。
    static let heartbeatInterval: TimeInterval = 1.0
    /// JS 側の ping 途絶のしきい値（ミリ秒）。
    static let heartbeatTimeoutMS = 3000
    static let messageHandlerName = "dictation"
    private static let baseURL = URL(string: "https://moko.invalid/")

    enum Phase: Equatable {
        case idle
        case preparing
        case recording
        case finishing
        case unavailable(String)
    }

    var onPhaseChange: ((Phase) -> Void)?
    var onTextChange: ((String) -> Void)?
    var onRecognitionEnded: (() -> Void)?

    private(set) var phase: Phase = .idle {
        didSet {
            if phase != oldValue {
                onPhaseChange?(phase)
            }
        }
    }

    var isActive: Bool {
        switch phase {
        case .preparing, .recording, .finishing:
            return true
        case .idle, .unavailable:
            return false
        }
    }

    private var webView: WKWebView?
    private var heartbeatTimer: Timer?
    private var startTimeoutWork: DispatchWorkItem?
    private var finishTimeoutWork: DispatchWorkItem?
    private var silenceStopWork: DispatchWorkItem?
    private var noSpeechWork: DispatchWorkItem?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// v0.6.0: audioFormat は init() で 1 度だけ生成して使い回す。
    private let audioFormat: AVAudioFormat?
    /// v0.6.0: 再利用中の WKWebView に音声入力ページが読み込み済みか。
    private var isPageLoaded = false
    private var lastText = ""
    /// v0.5.0-exp2: start() 時点の拡張側の許可状態の生値（診断用。dictationStatus に残す）。
    private(set) var startDiagnostics = ""

    override init() {
        audioFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: DictationManager.sampleRate,
            channels: 1,
            interleaved: true
        )
        super.init()
    }

    static func rawSpeechAuthText(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined(raw=\(status.rawValue))"
        case .denied: return "denied(raw=\(status.rawValue))"
        case .restricted: return "restricted(raw=\(status.rawValue))"
        case .authorized: return "authorized(raw=\(status.rawValue))"
        @unknown default: return "unknown(raw=\(status.rawValue))"
        }
    }

    static func rawMicrophoneText(_ permission: AVAudioSession.RecordPermission) -> String {
        switch permission {
        case .undetermined: return "undetermined(raw=\(permission.rawValue))"
        case .denied: return "denied(raw=\(permission.rawValue))"
        case .granted: return "granted(raw=\(permission.rawValue))"
        @unknown default: return "unknown(raw=\(permission.rawValue))"
        }
    }

    deinit {
        heartbeatTimer?.invalidate()
        startTimeoutWork?.cancel()
        finishTimeoutWork?.cancel()
        silenceStopWork?.cancel()
        noSpeechWork?.cancel()
        task?.cancel()
    }

    // MARK: - Start / Stop

    /// マイクボタン押下で呼ぶ。前提を確認し、WKWebView を遅延生成して録音を始める。
    func start(in view: UIView) {
        guard !isActive else { return }
        cancelRecognition()
        cancelStartTimeout()
        cancelFinishTimeout()
        cancelSilenceStopTimer()
        cancelNoSpeechTimeout()
        lastText = ""

        // v0.5.0-exp2: 開始時点の .appex 側の許可状態の生値を残す（dictationStatus に載せる）。
        let speechAuth = SFSpeechRecognizer.authorizationStatus()
        let mic = DictationCapability.microphoneStatus()
        startDiagnostics = "speechAuth=\(Self.rawSpeechAuthText(speechAuth)) mic=\(Self.rawMicrophoneText(mic))"

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: DictationCapability.localeIdentifier)) else {
            phase = .unavailable("ja-JPの音声認識が利用できません")
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            phase = .unavailable("オンデバイス認識に非対応")
            return
        }
        // v0.5.0-exp2: authorizationStatus() == .authorized / microphoneStatus() == .granted の
        // 事前ブロックは外した。拡張側では .notDetermined / .undetermined を返すケースがあり、
        // ここで止めずに recognitionTask と getUserMedia を実際に走らせて結果のエラーを出す。
        // v0.6.0: audioFormat は init() で 1 度だけ生成済み。
        guard audioFormat != nil else {
            phase = .unavailable("音声処理の初期化に失敗")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        self.request = request
        self.recognizer = recognizer
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                self?.handleRecognition(result: result, error: error)
            }
        }
        phase = .preparing
        if let webView = webView, isPageLoaded {
            // v0.6.0: 待機中の WKWebView を再利用し、JS の __mokoStart() だけ呼んで即座に録音を始める。
            webView.evaluateJavaScript("window.__mokoStart && window.__mokoStart(); 0", completionHandler: nil)
        } else {
            teardownWebView()
            createWebView(in: view)
        }
        scheduleStartTimeout()
    }

    /// 録音中・準備中にもう一度マイクボタンが押されたとき、または無音自動停止タイマーから呼ばれる。
    /// 録音を止めて最終結果を待つ。
    func stop() {
        switch phase {
        case .idle, .unavailable, .finishing:
            return
        case .preparing:
            teardownWebView()
            cancelRecognition()
            phase = .idle
            onRecognitionEnded?()
        case .recording:
            phase = .finishing
            cancelSilenceStopTimer()
            cancelNoSpeechTimeout()
            stopHeartbeat()
            // v0.6.0: 停止時は JS の track.stop() / AudioContext.close() を即座に実行してマイクを確実にオフにし、
            // 読み込んだままの WKWebView は再利用のため残す。
            stopCaptureKeepingWebView()
            request?.endAudio()
            scheduleFinishTimeout()
        }
    }

    /// 画面非表示・キー入力の割り込み・メモリ警告などで即座に止めて WebView ごと破棄する（挿入済みテキストはそのまま残す）。
    func cancel() {
        guard isActive || webView != nil else { return }
        teardownWebView()
        cancelRecognition()
        cancelStartTimeout()
        cancelFinishTimeout()
        cancelSilenceStopTimer()
        cancelNoSpeechTimeout()
        phase = .idle
        onRecognitionEnded?()
    }

    // MARK: - WKWebView

    private func createWebView(in view: UIView) {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(WeakScriptMessageHandler(self), name: Self.messageHandlerName)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
        webView.alpha = 0.01
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.uiDelegate = self
        webView.navigationDelegate = self
        view.addSubview(webView)
        view.sendSubviewToBack(webView)
        self.webView = webView
        isPageLoaded = false
        webView.loadHTMLString(Self.page, baseURL: Self.baseURL)
    }

    /// v0.6.0: 録音停止時にマイクだけを即座にオフにする（JS の track.stop() / AudioContext.close()）。
    /// WKWebView 自体は破棄せず、待機状態のままキーボードが開いている間だけ再利用する。
    private func stopCaptureKeepingWebView() {
        guard let webView = webView else { return }
        webView.evaluateJavaScript("window.__mokoStop && window.__mokoStop(); 0", completionHandler: nil)
    }

    private func teardownWebView() {
        stopHeartbeat()
        cancelStartTimeout()
        cancelSilenceStopTimer()
        cancelNoSpeechTimeout()
        isPageLoaded = false
        guard let webView = webView else { return }
        webView.evaluateJavaScript("window.__mokoStop && window.__mokoStop(); 0", completionHandler: nil)
        webView.stopLoading()
        webView.uiDelegate = nil
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
        webView.removeFromSuperview()
        self.webView = nil
    }

    // MARK: - Timeouts / heartbeat

    private func scheduleStartTimeout() {
        cancelStartTimeout()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.phase == .preparing else { return }
            self.fail(reason: "起動タイムアウト")
        }
        startTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout, execute: work)
    }

    private func cancelStartTimeout() {
        startTimeoutWork?.cancel()
        startTimeoutWork = nil
    }

    private func scheduleFinishTimeout() {
        cancelFinishTimeout()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.phase == .finishing else { return }
            self.finishRecognition()
        }
        finishTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finishTimeout, execute: work)
    }

    private func cancelFinishTimeout() {
        finishTimeoutWork?.cancel()
        finishTimeoutWork = nil
    }

    /// v0.6.0: 認識テキストが更新されるたびに呼び直し、2.0 秒間更新がなければ自動で stop() する。
    private func scheduleSilenceStopTimer() {
        cancelSilenceStopTimer()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.phase == .recording else { return }
            self.stop()
        }
        silenceStopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.silenceStopDelay, execute: work)
    }

    private func cancelSilenceStopTimer() {
        silenceStopWork?.cancel()
        silenceStopWork = nil
    }

    /// v0.6.0: 録音開始後に一度も発話テキストが出ないとき、5.0 秒で自動 stop() して押しっぱなし事故を防ぐ。
    private func scheduleNoSpeechTimeout() {
        cancelNoSpeechTimeout()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.phase == .recording, self.lastText.isEmpty else { return }
            self.stop()
        }
        noSpeechWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.noSpeechTimeout, execute: work)
    }

    private func cancelNoSpeechTimeout() {
        noSpeechWork?.cancel()
        noSpeechWork = nil
    }

    private func startHeartbeat() {
        stopHeartbeat()
        let timer = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { [weak self] _ in
            guard let self = self, self.phase == .recording, let webView = self.webView else { return }
            webView.evaluateJavaScript("window.__mokoPing && window.__mokoPing(); 0", completionHandler: nil)
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    private func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    // MARK: - JS messages

    fileprivate func handleMessage(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "started":
            guard phase == .preparing else { return }
            cancelStartTimeout()
            phase = .recording
            startHeartbeat()
            scheduleNoSpeechTimeout()
        case "chunk":
            guard phase == .recording,
                  let base64 = message["data"] as? String,
                  let data = Data(base64Encoded: base64) else { return }
            appendAudio(data)
        case "error":
            guard phase == .preparing || phase == .recording else { return }
            fail(reason: Self.shortErrorMessage(message["message"] as? String))
        case "stopped":
            guard phase == .recording else { return }
            fail(reason: "録音が中断されました")
        default:
            break
        }
    }

    /// v0.5.0-exp2: JS 側 getUserMedia のエラー名・メッセージを削らず短い文言で出す。
    private static func shortErrorMessage(_ raw: String?) -> String {
        let text = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        if text.isEmpty {
            return "getUserMedia失敗（詳細なし）"
        }
        let clipped = text.count > 90 ? String(text.prefix(90)) + "…" : text
        return "getUserMedia失敗: \(clipped)"
    }

    /// v0.5.0-exp2: 認識タスクが返したエラーの domain / code / localizedDescription を残す。
    private static func shortRecognitionError(_ error: Error) -> String {
        let ns = error as NSError
        let desc = ns.localizedDescription.replacingOccurrences(of: "\n", with: " ")
        let clipped = desc.count > 60 ? String(desc.prefix(60)) + "…" : desc
        return "音声認識エラー: \(ns.domain)(\(ns.code)) \(clipped)"
    }

    // MARK: - Audio / Recognition

    private func appendAudio(_ data: Data) {
        guard let request = request, let format = audioFormat else { return }
        let frames = AVAudioFrameCount(data.count / 2)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, let channel = buffer.int16ChannelData?[0] else { return }
            memcpy(channel, base, Int(frames) * MemoryLayout<Int16>.size)
        }
        request.append(buffer)
    }

    private func handleRecognition(result: SFSpeechRecognitionResult?, error: Error?) {
        guard isActive else { return }
        if let result = result {
            let text = result.bestTranscription.formattedString
            if text != lastText {
                lastText = text
                onTextChange?(text)
                if !text.isEmpty {
                    // v0.6.0: 発話テキストが出たので無発話タイマーを止め、2.0 秒の無音自動停止を張り直す。
                    cancelNoSpeechTimeout()
                    if phase == .recording {
                        scheduleSilenceStopTimer()
                    }
                }
            }
            if result.isFinal {
                // v0.6.0: isFinal が来たら即座にマイクを停止して確定・idle へ戻す。
                finishRecognition()
                return
            }
            if phase == .finishing {
                scheduleFinishTimeout()
            }
        }
        if let error = error {
            if lastText.isEmpty {
                if phase == .finishing {
                    finishRecognition()
                } else {
                    fail(reason: Self.shortRecognitionError(error))
                }
            } else if phase == .finishing {
                // 停止後に endAudio() へ応答して届く終了エラー（無発話など）は確定扱い。WebView は再利用のため残す。
                finishRecognition()
            } else {
                // 録音中に認識エラー: テキストは残しつつ、エラー時は従来通り WebView を完全破棄する。
                finishRecognition(teardown: true)
            }
        }
    }

    private func cancelRecognition() {
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        recognizer = nil
        lastText = ""
    }

    private func finishRecognition(teardown: Bool = false) {
        stopHeartbeat()
        cancelStartTimeout()
        cancelFinishTimeout()
        cancelSilenceStopTimer()
        cancelNoSpeechTimeout()
        if teardown {
            teardownWebView()
        } else {
            // v0.6.0: マイクだけを即座にオフにし、読み込んだままの WKWebView は再利用のため残す。
            stopCaptureKeepingWebView()
        }
        cancelRecognition()
        phase = .idle
        onRecognitionEnded?()
    }

    private func fail(reason: String) {
        teardownWebView()
        cancelStartTimeout()
        cancelFinishTimeout()
        cancelSilenceStopTimer()
        cancelNoSpeechTimeout()
        cancelRecognition()
        phase = .unavailable(reason)
        onRecognitionEnded?()
    }

    // MARK: - Page

    static let page = """
    <!doctype html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'></head><body><script>
    (function () {
      'use strict';
      var targetRate = 16000;
      var chunkSamples = 1600;
      function post(msg) {
        try { window.webkit.messageHandlers.dictation.postMessage(msg); } catch (e) {}
      }
      var lastHeartbeat = performance.now();
      window.__mokoPing = function () { lastHeartbeat = performance.now(); };
      var stopCapture = function () {};
      window.__mokoStop = function () { stopCapture(); };
      window.__mokoStart = async function () {
        var stopping = false;
        var stream;
        var context;
        var source;
        var processor;
        var sink;
        var watchdog;
        var audioSession = navigator.audioSession;
        var previousType = audioSession && audioSession.type ? audioSession.type : null;
        var cleanup = function () {
          if (stopping) { return; }
          stopping = true;
          clearInterval(watchdog);
          if (processor) {
            processor.onaudioprocess = null;
            try { processor.disconnect(); } catch (e) {}
          }
          if (source) { try { source.disconnect(); } catch (e) {} }
          if (sink) { try { sink.disconnect(); } catch (e) {} }
          if (stream) {
            try { stream.getTracks().forEach(function (t) { t.stop(); }); } catch (e) {}
          }
          if (context && context.state !== 'closed') {
            try {
              var p = context.close();
              if (p && p.catch) { p.catch(function () {}); }
            } catch (e) {}
          }
          context = null;
          stream = null;
          source = null;
          processor = null;
          sink = null;
          if (previousType && audioSession) { try { audioSession.type = previousType; } catch (e) {} }
        };
        var interrupted = function (reason) {
          if (stopping) { return; }
          cleanup();
          post({ type: 'stopped', reason: reason });
        };
        stopCapture = cleanup;
        try {
          if (audioSession) { try { audioSession.type = 'play-and-record'; } catch (e) {} }
          if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
            throw new Error('NotSupportedError: getUserMedia unavailable');
          }
          stream = await navigator.mediaDevices.getUserMedia({
            audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
            video: false
          });
          if (stopping) {
            stream.getTracks().forEach(function (t) { t.stop(); });
            return;
          }
          var track = stream.getAudioTracks()[0];
          if (track) { track.onended = function () { interrupted('track-ended'); }; }
          var AudioCtx = window.AudioContext || window.webkitAudioContext;
          if (!AudioCtx) { throw new Error('NotSupportedError: AudioContext unavailable'); }
          context = new AudioCtx();
          await context.resume();
          processor = context.createScriptProcessor(2048, 1, 1);
          sink = context.createGain();
          sink.gain.value = 0;
          processor.connect(sink);
          sink.connect(context.destination);
          source = context.createMediaStreamSource(stream);
          source.connect(processor);
          lastHeartbeat = performance.now();
          watchdog = setInterval(function () {
            if (performance.now() - lastHeartbeat > 3000) { interrupted('heartbeat'); }
          }, 500);
          var step = context.sampleRate / targetRate;
          var chunk = new Int16Array(chunkSamples);
          var filled = 0;
          var position = 0;
          var sum = 0;
          var count = 0;
          var flush = function () {
            var bytes = new Uint8Array(chunk.buffer, 0, chunkSamples * 2);
            var binary = '';
            for (var i = 0; i < bytes.length; i += 0x8000) {
              binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
            }
            post({ type: 'chunk', data: btoa(binary) });
          };
          processor.onaudioprocess = function (event) {
            if (stopping) { return; }
            var input = event.inputBuffer.getChannelData(0);
            for (var i = 0; i < input.length; i++) {
              var s = input[i];
              sum += s;
              count += 1;
              position += 1;
              if (position >= step) {
                position -= step;
                var v = sum / count;
                if (v > 1) { v = 1; } else if (v < -1) { v = -1; }
                chunk[filled] = Math.round(v < 0 ? v * 32768 : v * 32767);
                filled += 1;
                sum = 0;
                count = 0;
                if (filled >= chunkSamples) { flush(); filled = 0; }
              }
            }
          };
          post({ type: 'started', sampleRate: context.sampleRate });
        } catch (error) {
          if (stopping) { return; }
          cleanup();
          var name = error && error.name ? error.name : 'Error';
          var message = error && error.message ? error.message : '';
          post({ type: 'error', message: name + ': ' + message });
        }
      };
    })();
    </script></body></html>
    """
}

extension DictationManager: WKUIDelegate, WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        isPageLoaded = true
        guard phase == .preparing else { return }
        webView.evaluateJavaScript("window.__mokoStart && window.__mokoStart(); 0", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, isActive else { return }
        fail(reason: "音声入力の読み込みに失敗")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, isActive else { return }
        fail(reason: "音声入力の読み込みに失敗")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        fail(reason: "WebKitのプロセスが終了しました")
    }
}

/// WKUserContentController との循環参照を切るためのメッセージハンドラ。
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: DictationManager?

    init(_ target: DictationManager) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handleMessage(message.body)
    }
}
