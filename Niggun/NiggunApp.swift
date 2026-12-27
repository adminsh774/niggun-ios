import SwiftUI
import WebKit
import AVFoundation
import MediaPlayer

@main
struct NiggunApp: App {
    init() {
        // 1.0.20: category only; the session is activated when Niggun starts playing (launching the app
        // no longer stops music playing in another app)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }
    var body: some Scene { WindowGroup { ContentView().onOpenURL { _ in NotificationCenter.default.post(name: Notification.Name("NiggunOpenPlayer"), object: nil) } } }
}

struct ContentView: View {
    var body: some View { WebView().ignoresSafeArea() }
}

// MARK: - YouTube direct resolver (port of Android YtDirect.kt)
struct YtClient { let name: String; let version: String; let id: Int; let ua: String; let ctx: [String: Any] }
struct YtStream { let url: String; let ua: String; let mime: String; let client: String; let clientIndex: Int; let expiresAtMs: Int64; let duration: Double }

enum YtDirect {
    static let builtIn: [YtClient] = [
        YtClient(name: "VISIONOS", version: "1.02", id: 101,
                 ua: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                 ctx: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "26.5.23O471"]),
        YtClient(name: "IOS_PRODUCER", version: "0.147.945", id: 92,
                 ua: "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
                 ctx: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]),
    ]
    static var remote: [YtClient]? = nil
    static var remoteTried = false
    static var visitor: String? = nil
    static var lastDebug = ""

    static func validId(_ id: String) -> Bool {
        id.range(of: "^[\\w-]{11}$", options: .regularExpression) != nil
    }

    static func clients() async -> [YtClient] {
        if !remoteTried {
            remoteTried = true
            var remoteReq = URLRequest(url: URL(string: "https://play.sh774.uk/api/ytdirect")!)
            remoteReq.timeoutInterval = 4 // Android: callTimeout 4s for /api/ytdirect
            if let (data, resp) = try? await URLSession.shared.data(for: remoteReq),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arr = obj["clients"] as? [[String: Any]], !arr.isEmpty {
                // Android parseClients is strict: any malformed entry rejects the whole table
                var parsed: [YtClient] = []
                var valid = true
                for o in arr {
                    guard let n = o["name"] as? String, let v = o["version"] as? String,
                          let i = o["id"] as? Int, let ua = o["ua"] as? String else { valid = false; break }
                    parsed.append(YtClient(name: n, version: v, id: i, ua: ua, ctx: o["ctx"] as? [String: Any] ?? [:]))
                }
                if valid && !parsed.isEmpty { remote = parsed }
            }
        }
        return remote ?? builtIn
    }

    static func resolve(_ id: String, startAt: Int = 0) async -> YtStream? {
        lastDebug = ""
        guard validId(id) else { lastDebug = "badid"; return nil }
        let list = await clients()
        for k in list.indices {
            let cl = list[(startAt + k) % list.count]
            if let s = await player(cl, id, index: (startAt + k) % list.count) { return s }
        }
        return nil
    }

    static func player(_ cl: YtClient, _ id: String, index: Int) async -> YtStream? {
        var client = cl.ctx
        client["clientName"] = cl.name; client["clientVersion"] = cl.version
        client["hl"] = "en"; client["gl"] = "US"
        if let v = visitor { client["visitorData"] = v }
        let body: [String: Any] = ["context": ["client": client], "videoId": id,
                                   "contentCheckOk": true, "racyCheckOk": true]
        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 10 // Android: connect 8s / read 10s
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(cl.ua, forHTTPHeaderField: "User-Agent")
        req.setValue(String(cl.id), forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(cl.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        if let v = visitor { req.setValue(v, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let vd = (j["responseContext"] as? [String: Any])?["visitorData"] as? String, !vd.isEmpty { visitor = vd }
        lastDebug += cl.name + ":" + (((j["playabilityStatus"] as? [String: Any])?["status"] as? String) ?? "?") + " "
        guard (j["playabilityStatus"] as? [String: Any])?["status"] as? String == "OK",
              let sd = j["streamingData"] as? [String: Any],
              let fmts = sd["adaptiveFormats"] as? [[String: Any]] else { lastDebug += "nofmts "; return nil }
        var best: [String: Any]? = nil; var bestScore: Int64 = -1
        for f in fmts {
            let mime = f["mimeType"] as? String ?? ""
            let url = f["url"] as? String ?? ""
            // Android pick(): audio/*, AAC scored +1e9 over Opus, highest bitrate, no host whitelist.
            // iOS deviation: AVPlayer cannot play Opus/webm, so AAC (audio/mp4) only.
            guard mime.hasPrefix("audio/mp4"), !url.isEmpty, f["drmFamilies"] == nil else { continue }
            let score: Int64 = 1_000_000_000 + Int64(f["bitrate"] as? Int ?? 0)
            if score > bestScore { best = f; bestScore = score }
        }
        guard let url = best?["url"] as? String else { lastDebug += "noaac "; return nil }
        let length = Double((j["videoDetails"] as? [String: Any])?["lengthSeconds"] as? String ?? "") ?? 0
        let ttl = max(60, sd["expiresInSeconds"] as? Int ?? 6 * 3600) // Android Stream.expiresAtMs
        let mime = (best?["mimeType"] as? String ?? "").components(separatedBy: ";").first ?? ""
        return YtStream(url: url, ua: cl.ua, mime: mime, client: cl.name, clientIndex: index,
                        expiresAtMs: Int64(Date().timeIntervalSince1970 * 1000) + Int64(ttl) * 1000, duration: length)
    }
}

// MARK: - Native player (port of Android NativePlayer.kt)
final class NativePlayer: NSObject {
    static let shared = NativePlayer()
    let player = AVPlayer()
    var webView: WKWebView?
    private var owner = ""
    private var curSeq = 0
    private var readySent = false
    private var endedSent = false // 1.0.17: AVPlayer duration is doubled, DidPlayToEnd never fires at real end
    private var ytId: String? = nil
    private var ytClient = 0
    private var ytRetryAt: Date? = nil // Android: one 403 re-resolve, reset after 60s of ready
    private var pendingSeek: Double = -1
    private var wantPlay = false // Android playWhenReady: false on load, play() persists it
    private var expectedDuration: Double = 0
    // AVPlayer reports roughly double duration/position for these streams; scale by the
    // known track length from YouTube instead of guessing from the URL (the load URL is
    // niggun-yt:<id>, so it never contains "invidious"/"latest_version").
    private func scale() -> Double {
        if let d = player.currentItem?.duration.seconds, d.isFinite, expectedDuration > 30, d > expectedDuration * 1.4 { return d / expectedDuration }
        return 1 // Android/ExoPlayer needs no scaling; never guess 2x from the URL
    }
    private var timeObserver: Any?
    private var statusObs: NSKeyValueObservation?
    private var rateObs: NSKeyValueObservation?
    private var meta: [String: Any] = [:]; private var artworkURL = ""; private var artworkImage: UIImage?; private var artworkTrackId = ""

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        NotificationCenter.default.addObserver(self, selector: #selector(ended),
            name: .AVPlayerItemDidPlayToEndTime, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(failed(_:)),
            name: .AVPlayerItemFailedToPlayToEndTime, object: nil)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main) { [weak self] _ in
            guard let self, self.player.rate > 0 else { return }
            if !self.endedSent, self.expectedDuration > 30, self.player.currentTime().seconds >= self.expectedDuration - 0.5 {
                self.endedSent = true; self.player.pause(); self.debug("ended at real duration"); self.emit("ended", 0, 0); return
            }
            self.emit("pos", self.posMs(), self.durMs())
            self.updateNowPlaying()
        }
        rateObs = player.observe(\.rate, options: [.new]) { [weak self] p, _ in
            guard let self, p.currentItem != nil else { return }
            if p.rate > 0 { self.emit("playing", self.posMs(), self.durMs()) }
            else { self.emit("paused", self.posMs(), self.durMs()) }
            self.updateNowPlaying()
        }
        setupRemoteCommands()
        // 1.0.20: after a phone call / Siri / alarm, resume if Niggun was playing and iOS says it may
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let info = n.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            let opts = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if opts.contains(.shouldResume), self.wantPlay, self.player.currentItem != nil { self.activate(); self.player.play() }
        }
    }
    func activate() { try? AVAudioSession.sharedInstance().setActive(true) }

    private func posMs() -> Int64 { Int64(player.currentTime().seconds * 1000) } // 1.0.17: AVPlayer position is real-time; only duration is doubled
    private func durMs() -> Int64 {
        guard let d = player.currentItem?.duration.seconds, d.isFinite else { return -1 }
        return Int64(d * 1000 / scale())
    }
    func emit(_ type: String, _ a: Int64, _ b: Int64) {
        guard !owner.isEmpty else { return }
        let js = "window.__niggunNativeEvent&&window.__niggunNativeEvent('\(owner)',\(curSeq),'\(type)',\(a),\(b))"
        DispatchQueue.main.async { self.webView?.evaluateJavaScript(js, completionHandler: nil) }
    }
    func debug(_ msg: String) {
        let safe = msg.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\n", with: " ")
        DispatchQueue.main.async { self.webView?.evaluateJavaScript("window.__niggunDebug&&window.__niggunDebug('\(safe)')", completionHandler: nil) }
    }
    func action(_ a: String) {
        DispatchQueue.main.async {
            self.webView?.evaluateJavaScript("window.__niggunAction&&window.__niggunAction('\(a)')", completionHandler: nil)
        }
    }

    static func isRelayAudio(_ s: String) -> Bool { s.contains("/api/audio/") || s.contains("audio.sh774.uk") }
    func load(ch: String, seq: Int, url: String) {
        // Android JsBridge.load: niggun-yt needs a valid id; only http(s) otherwise; relay refused.
        // latest_version/Invidious/googlevideo URLs pass through to the player as-is (no re-resolve loop).
        // play-bugs (2026.12.27): stop the previous song before taking the new owner / number, so its "paused" does not
        // reach the page as the new song's state (the play / pause button showed play while the new song played)
        owner = ""; if player.rate > 0 { player.pause() }
        owner = ch; curSeq = seq; readySent = false; endedSent = false; ytRetryAt = nil; pendingSeek = -1; wantPlay = false; expectedDuration = 0
        debug("load " + url)
        if url.hasPrefix("niggun-yt:") {
            let id = String(url.dropFirst("niggun-yt:".count))
            guard YtDirect.validId(id) else { debug("bad id"); emit("error", 9001, 0); return }
            if artworkTrackId != id { artworkTrackId = id; artworkImage = nil; artworkURL = ""; loadArtwork("https://i.ytimg.com/vi/" + id + "/maxresdefault.jpg", trackId: id) }
            ytId = id; ytClient = 0
            player.pause(); player.replaceCurrentItem(with: nil) // previous song stops now
            resolveYt(id: id, seq: seq, startClient: 0, pos: -1, play: nil)
        } else if (url.hasPrefix("https://") || url.hasPrefix("http://")), !Self.isRelayAudio(url), let u = URL(string: url) {
            ytId = nil
            setItem(u, ua: nil, start: 0)
        } else {
            debug("load refused"); emit("error", 9001, 0)
        }
    }

    private func resolveYt(id: String, seq: Int, startClient: Int, pos: Double, play: Bool?) {
        Task {
            let r = await YtDirect.resolve(id, startAt: startClient)
            await MainActor.run {
                guard seq == self.curSeq, self.ytId == id else { return }
                self.debug("yt resolve: " + YtDirect.lastDebug)
                guard let r, let u = URL(string: r.url) else {
                    self.emit("error", 9001, 0); return // Android ERR_YT_RESOLVE: web UI falls back
                }
                self.ytClient = r.clientIndex; self.expectedDuration = r.duration
                self.debug("yt ok " + r.client + " " + r.mime)
                let start = pos >= 0 ? pos : max(0, self.pendingSeek)
                self.pendingSeek = -1
                self.setItem(u, ua: r.ua, start: start)
                if let play { self.wantPlay = play }; if self.wantPlay { self.activate(); self.player.play() }
            }
        }
    }

    private func setItem(_ url: URL, ua: String?, start: Double) {
        var headers: [String: String] = [:]
        if let ua { headers["User-Agent"] = ua }
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        statusObs = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard let self else { return }
            if item.status == .readyToPlay {
                if let at = self.ytRetryAt, Date().timeIntervalSince(at) > 60 { self.ytRetryAt = nil }; if self.wantPlay { self.player.play() }; if !self.readySent { self.readySent = true; self.debug("ready durMs=" + String(self.durMs()) + " scale=" + String(self.scale()) + " exp=" + String(self.expectedDuration)); self.emit("ready", self.durMs(), 0) }
            } else if item.status == .failed {
                self.debug("item failed: " + (item.error?.localizedDescription ?? "?"))
                self.handleError()
            }
        }
        player.replaceCurrentItem(with: item)
        if start > 0 { player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
    }

    private func handleError() {
        // Android onPlayerError: re-resolve once, next client, only on IO bad HTTP status (403 expiry).
        // AVPlayer does not expose the HTTP status reliably; treat item failure of a YT stream the same,
        // but keep Android's once-per-song + 60s-reset guard and preserve position/playWhenReady.
        if let id = ytId, ytRetryAt == nil {
            ytRetryAt = Date()
            resolveYt(id: id, seq: curSeq, startClient: ytClient + 1,
                      pos: max(0, player.currentTime().seconds), play: wantPlay)
            return
        }
        emit("error", 1, 0)
    }
    @objc private func ended() { emit("ended", 0, 0) }
    @objc private func failed(_ n: Notification) { handleError() }

    private func mine(_ ch: String, _ seq: Int) -> Bool { ch == owner && seq == curSeq }
    func play(ch: String, seq: Int) { guard mine(ch, seq) else { return }; wantPlay = true; debug("play item=" + String(player.currentItem != nil))
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0, player.currentTime().seconds >= d - 0.5 { player.seek(to: .zero) }
        activate(); player.play() }
    func pause(ch: String, seq: Int) { guard mine(ch, seq) else { return }; wantPlay = false; player.pause() }
    func seek(ch: String, seq: Int, ms: Double) {
        guard mine(ch, seq) else { return }
        if ytId != nil && player.currentItem == nil { pendingSeek = ms / 1000 }
        else { let t = ms / 1000; debug("seek ms=" + String(Int(ms)) + " t=" + String(t)); player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] ok in self?.debug("seek done ok=" + String(ok) + " pos=" + String(self?.posMs() ?? -1)) } }
    }
    func stop(ch: String, seq: Int) {
        guard mine(ch, seq) else { return }
        player.pause(); player.replaceCurrentItem(with: nil); owner = ""; ytId = nil
    }
    func setExpectedDuration(_ d: Double) { if d > 30 { expectedDuration = d; updateNowPlaying() } }
    func setVolume(_ v: Double) { player.volume = Float(max(0, min(1, v))) }
    static func normalizedArtworkURL(_ raw: String) -> String { var s = raw.trimmingCharacters(in: .whitespacesAndNewlines); if s.hasPrefix("//") { s = "https:" + s }; if s.hasPrefix("/") { s = "https://play.sh774.uk" + s }; if !s.hasPrefix("http") && !s.hasPrefix("data:") && !s.isEmpty { s = "https://play.sh774.uk/" + s }; if s.contains("i.ytimg.com") && s.hasSuffix(".webp") { s = String(s.dropLast(5)) + ".jpg" }; if s.contains("i.ytimg.com"), let q = s.firstIndex(of: "?") { s = String(s[..<q]) }; return s.replacingOccurrences(of: " ", with: "%20") }; static func squareArtwork(_ img: UIImage) -> UIImage { let side = min(img.size.width, img.size.height); if side <= 0 { return img }; let format = UIGraphicsImageRendererFormat(); format.scale = 1; let scale = 512 / side; return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { _ in img.draw(in: CGRect(x: -(img.size.width - side) / 2 * scale, y: -(img.size.height - side) / 2 * scale, width: img.size.width * scale, height: img.size.height * scale)) } }; func loadArtwork(_ raw: String, trackId: String = "") { let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines); if trimmed.hasPrefix("data:"), let comma = trimmed.firstIndex(of: ","), let data = Data(base64Encoded: String(trimmed[trimmed.index(after: comma)...])), let img = UIImage(data: data) { let sq = Self.squareArtwork(img); artworkImage = sq; artworkURL = "data:"; meta[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: sq.size) { _ in sq }; updateNowPlaying(); return }; let s = Self.normalizedArtworkURL(raw); if s.isEmpty { return }; if s == artworkURL && artworkImage != nil { updateNowPlaying(); return }; artworkURL = s; if !trackId.isEmpty { artworkTrackId = trackId }; if s.hasPrefix("data:"), let comma = s.firstIndex(of: ","), let data = Data(base64Encoded: String(s[s.index(after: comma)...])), let img = UIImage(data: data) { let sq = Self.squareArtwork(img); artworkImage = sq; meta[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: sq.size) { _ in sq }; updateNowPlaying(); return }; guard let u = URL(string: s) else { return }; var req = URLRequest(url: u); req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent"); req.setValue("image/*", forHTTPHeaderField: "Accept"); URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in guard let self, self.artworkURL == s, let data, let img = UIImage(data: data) else { return }; if let http = resp as? HTTPURLResponse, http.statusCode != 200 { if s.contains("maxresdefault") { self.loadArtwork(s.replacingOccurrences(of: "maxresdefault", with: "hqdefault"), trackId: trackId) }; return }; DispatchQueue.main.async { let sq = Self.squareArtwork(img); self.artworkImage = sq; self.meta[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: sq.size) { _ in sq }; self.updateNowPlaying() } }.resume() }; func setMetadata(title: String, artist: String, album: String, art: String) {
        meta = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: artist,
                MPMediaItemPropertyAlbumTitle: album]
        updateNowPlaying()
        loadArtwork(art); if false, let u = URL(string: art) {
            URLSession.shared.dataTask(with: u) { data, _, _ in
                guard let data, let img = UIImage(data: data) else { return }
                DispatchQueue.main.async {
                    self.meta[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                    self.updateNowPlaying()
                }
            }.resume()
        }
    }
    private func updateNowPlaying() {
        var info = meta; if let img = artworkImage { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img } }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime().seconds
        if let d = player.currentItem?.duration.seconds, d.isFinite { info[MPMediaItemPropertyPlaybackDuration] = d / scale() }
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info; MPNowPlayingInfoCenter.default().playbackState = player.rate > 0 ? .playing : .paused
    }
    func setSkipMode(_ on: Bool) { let c = MPRemoteCommandCenter.shared(); c.skipForwardCommand.isEnabled = on; c.skipBackwardCommand.isEnabled = on; c.nextTrackCommand.isEnabled = !on; c.previousTrackCommand.isEnabled = !on }
    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        // 1.0.20: lock-screen play/pause keep wantPlay in step (a later ready/interruption no longer undoes them)
        c.playCommand.addTarget { [weak self] _ in self?.wantPlay = true; self?.activate(); self?.player.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.wantPlay = false; self?.player.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if self.player.rate > 0 { self.wantPlay = false; self.player.pause() } else { self.wantPlay = true; self.activate(); self.player.play() }; return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.action("nexttrack"); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.action("previoustrack"); return .success }
        c.skipForwardCommand.preferredIntervals = [30]
        c.skipForwardCommand.addTarget { [weak self] _ in self?.action("seekforward"); return .success }
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.addTarget { [weak self] _ in self?.action("seekbackward"); return .success }
        // 1.0.17: music default next/previous; podcasts switch via setSkipMode
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
        c.nextTrackCommand.isEnabled = true
        c.previousTrackCommand.isEnabled = true
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let self, let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self.player.seek(to: CMTime(seconds: e.positionTime, preferredTimescale: 600)); return .success
        }
    }
}

// MARK: - Web view + JS bridge shim (window.NiggunNative, same surface as Android)
final class Bridge: NSObject, WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let d = m.body as? [String: Any], let fn = d["fn"] as? String else { return }
        let p = NativePlayer.shared
        let ch = d["ch"] as? String ?? ""; let seq = d["seq"] as? Int ?? 0
        DispatchQueue.main.async {
            switch fn {
            case "load": p.load(ch: ch, seq: seq, url: d["url"] as? String ?? "")
            case "play": p.play(ch: ch, seq: seq)
            case "pause": p.pause(ch: ch, seq: seq)
            case "seek": p.seek(ch: ch, seq: seq, ms: d["ms"] as? Double ?? 0)
            case "stop": p.stop(ch: ch, seq: seq)
            case "setVolume": p.setVolume(d["v"] as? Double ?? 1)
            case "setExpectedDuration": p.setExpectedDuration(d["d"] as? Double ?? 0)
            case "setMetadata":
                p.setMetadata(title: d["title"] as? String ?? "", artist: d["artist"] as? String ?? "",
                              album: d["album"] as? String ?? "", art: d["art"] as? String ?? "")
            case "setSkipMode": p.setSkipMode(d["on"] as? Bool ?? false)
            case "share":
                let text = [d["text"] as? String ?? "", d["url"] as? String ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: "\n")
                let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                // 1.0.20: present from the topmost controller (a sheet already up made it a no-op) and anchor the
                // popover (iPad crashes on an unanchored activity sheet)
                let win = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap { $0.windows }.first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.windows.first
                var top = win?.rootViewController; while let p = top?.presentedViewController { top = p }
                if let pop = vc.popoverPresentationController, let v = top?.view { pop.sourceView = v; pop.sourceRect = CGRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1); pop.permittedArrowDirections = [] }
                top?.present(vc, animated: true)
            case "openExternal":
                if let u = URL(string: d["url"] as? String ?? "") { UIApplication.shared.open(u) }
            default: break
            }
        }
    }
}


// 1.0.17: serve bundled web/ over niggun-app://app/ (Android ApiProxy local-origin parity).
// file:// gave blank content (1.0.2 and 1.0.11): ES modules/fetch/origin restrictions.
final class BundledWebSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "niggun-app"
    private static let mime: [String: String] = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8",
        "mjs": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
        "json": "application/json; charset=utf-8", "webmanifest": "application/manifest+json",
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp",
        "svg": "image/svg+xml", "ico": "image/x-icon", "gif": "image/gif",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "woff": "font/woff", "woff2": "font/woff2",
        "ttf": "font/ttf", "txt": "text/plain; charset=utf-8",
    ]
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let webRoot = Bundle.main.url(forResource: "web", withExtension: nil) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        var rel = url.path.removingPercentEncoding ?? url.path
        if rel.hasPrefix("/") { rel.removeFirst() }
        if rel.isEmpty { rel = "index.html" }
        let rootPath = webRoot.standardizedFileURL.path
        var fileURL = webRoot.appendingPathComponent(rel).standardizedFileURL
        // Path traversal guard: resolved file must stay inside bundled web/
        guard fileURL.path == rootPath || fileURL.path.hasPrefix(rootPath + "/") else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile)); return
        }
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir) || isDir.boolValue {
            // SPA fallback: extensionless paths serve index.html; missing assets 404
            if (rel as NSString).pathExtension.isEmpty {
                fileURL = webRoot.appendingPathComponent("index.html")
            } else {
                let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "text/plain"])!
                urlSchemeTask.didReceive(resp); urlSchemeTask.didReceive(Data("not found".utf8)); urlSchemeTask.didFinish(); return
            }
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let type = Self.mime[fileURL.pathExtension.lowercased()] ?? "application/octet-stream"
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": type,
                                                  "Content-Length": String(data.count),
                                                  "Cache-Control": "no-cache"])!
        urlSchemeTask.didReceive(resp); urlSchemeTask.didReceive(data); urlSchemeTask.didFinish()
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

final class WebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    var didFallback = false
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // 1.0.20 (video fix): only a YouTube PAGE replacing the app is blocked. Before, every navigation containing
        // "youtube.com" was cancelled, including the video player's own iframe, so Video never loaded in the app.
        let host = navigationAction.request.url?.host?.lowercased() ?? ""
        let isYT = host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be"
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        if isYT && isMain { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
    // 1.0.20: links that open a new window (target=_blank: Terms/Privacy, a show's page) did nothing; open them in Safari
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url, ["http", "https", "mailto", "tel"].contains(u.scheme?.lowercased() ?? "") { UIApplication.shared.open(u) }
        return nil
    }
    // 1.0.20: a cancelled or interrupted load (blocked link, a newer navigation) is not a failure; before, it reloaded the app
    private func ignorable(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) || (e.domain == "WebKitErrorDomain" && e.code == 102)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if !ignorable(error) { fallback(webView) } }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if !ignorable(error) { fallback(webView) } }
    // 1.0.20: if the web content process dies (memory pressure in the background), reload instead of a blank screen
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.load(URLRequest(url: URL(string: "niggun-app://app/index.html")!)) }
    func fallback(_ webView: WKWebView) { if didFallback { return }; didFallback = true; webView.load(URLRequest(url: URL(string: "niggun-app://app/index.html")!)) }
}

struct WebView: UIViewRepresentable { func makeCoordinator() -> WebViewCoordinator { WebViewCoordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(BundledWebSchemeHandler(), forURLScheme: BundledWebSchemeHandler.scheme)
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" // 1.0.20: one source of truth (project.yml)
        let shim = """
        window.__niggunSeq = 0;
        try { Object.defineProperty(navigator, "serviceWorker", { value: undefined, configurable: true }); } catch (e) {}
        window.NiggunNative = {
          apiBase: function(){ return "https://play.sh774.uk"; },
          version: function(){ return "\(appVersion)"; } /* 1.0.20: from Info.plist (1.0.20 = web 2026.12.27.4) */,
          platform: function(){ return "ios"; } /* 1.0.19: in-app update check (/api/app-version) */,
          ytDirect: function(){ return true; },
          load: function(ch, url){ var s = ++window.__niggunSeq;
            window.webkit.messageHandlers.niggun.postMessage({fn:"load", ch:ch, seq:s, url:String(url)}); return s; },
          play: function(ch, seq){ window.webkit.messageHandlers.niggun.postMessage({fn:"play", ch:ch, seq:seq}); },
          pause: function(ch, seq){ window.webkit.messageHandlers.niggun.postMessage({fn:"pause", ch:ch, seq:seq}); },
          seek: function(ch, seq, ms){ window.webkit.messageHandlers.niggun.postMessage({fn:"seek", ch:ch, seq:seq, ms:ms}); },
          stop: function(ch, seq){ window.webkit.messageHandlers.niggun.postMessage({fn:"stop", ch:ch, seq:seq}); },
          setSkipMode: function(on){ window.webkit.messageHandlers.niggun.postMessage({fn:"setSkipMode", on:!!on}); },
          setVolume: function(v){ window.webkit.messageHandlers.niggun.postMessage({fn:"setVolume", v:v}); },
          setExpectedDuration: function(d){ window.webkit.messageHandlers.niggun.postMessage({fn:"setExpectedDuration", d:d}); },
          setMetadata: function(t,a,al,art){ window.webkit.messageHandlers.niggun.postMessage({fn:"setMetadata", title:t, artist:a, album:al, art:art}); },
          setBars: function(s,n){},
          share: function(t,x,u){ window.webkit.messageHandlers.niggun.postMessage({fn:"share", title:t, text:x, url:u}); },
          openExternal: function(u){ window.webkit.messageHandlers.niggun.postMessage({fn:"openExternal", url:u}); }
        };
        """
        config.userContentController.addUserScript(
            WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let path = Bundle.main.path(forResource: "native-bridge", ofType: "js"),
           let bridge = try? String(contentsOfFile: path, encoding: .utf8) {
            config.userContentController.addUserScript(
                WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        config.userContentController.add(Bridge(), name: "niggun")
        let view = WKWebView(frame: .zero, configuration: config)
view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
NotificationCenter.default.addObserver(forName: Notification.Name("NiggunOpenPlayer"), object: nil, queue: .main) { [weak view] _ in view?.evaluateJavaScript("window.__niggunOpenPlayer&&window.__niggunOpenPlayer()") }
NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak view] _ in view?.evaluateJavaScript("setTimeout(function(){window.__niggunOpenPlayer&&window.__niggunOpenPlayer()},80)") }
        view.allowsBackForwardNavigationGestures = true
        NativePlayer.shared.webView = view
        // 1.0.17 (Android parity): load the BUNDLED patched web UI first (nativeYt/__niggunAudio)
        // over niggun-app://app/ via BundledWebSchemeHandler — file:// renders blank.
        // API calls still go to https://play.sh774.uk via the bridge fetch intercept.
        if Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "web") != nil {
            view.load(URLRequest(url: URL(string: "niggun-app://app/index.html")!))
        } else {
            view.load(URLRequest(url: URL(string: "https://play.sh774.uk")!))
        }
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
