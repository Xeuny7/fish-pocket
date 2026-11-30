import CryptoKit
import Foundation
import ImageIO
import UIKit
import WebKit

/// The plugin store's copy on disk of what it last read: the index sources, each index's first page
/// in default order, README documents and remote icons. The store opens on it at once, offline too,
/// and reads again behind it. It lives under Caches: the system may clear it whenever it likes, and
/// nothing here is the only copy of anything.
enum PluginStoreCache {
    /// A change to what is written here moves to a new folder; the old ones are removed.
    private static let format = "v1"
    private static let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("plugin-store", isDirectory: true)
    private static let base = root.appendingPathComponent(format, isDirectory: true)
    /// One queue for every read and write, so a read never sees half a file and writes never pile up on the main thread.
    private static let queue = DispatchQueue(label: "plugin-store-cache", qos: .utility)

    /// Ceilings per folder; past one, the least recently used files go first.
    private static let limits: [String: (files: Int, bytes: Int64)] = [
        "listings": (32, 32 << 20),
        "readmes": (200, 32 << 20),
        "icons": (2_000, 64 << 20),
    ]

    // MARK: Documents

    static func indexes() async -> [JSON]? { await read("indexes.json")?.array }
    static func saveIndexes(_ indexes: [JSON]) { write("indexes.json", .array(indexes)) }

    /// An index's first page in default order, as `pluginMarket/search` answered it.
    static func listing(_ url: String) async -> JSON? { await read("listings/\(key(url)).json") }
    static func saveListing(_ url: String, _ result: JSON) { write("listings/\(key(url)).json", result) }

    /// A `pluginMarket/readEntryDetail` answer, per index, plugin, version and language.
    static func readme(_ parts: [String]) async -> JSON? { await read("readmes/\(key(parts.joined(separator: "\n"))).json") }
    static func saveReadme(_ parts: [String], _ detail: JSON) { write("readmes/\(key(parts.joined(separator: "\n"))).json", detail) }

    // MARK: Icons

    static func storedIcon(_ url: URL) async -> (data: Data, stale: Bool)? {
        let path = "icons/\(key(url.absoluteString))"
        return await onQueue {
            let file = base.appendingPathComponent(path)
            guard let info = try? file.resourceValues(forKeys: [.creationDateKey, .fileSizeKey]),
                  let size = info.fileSize, (1...iconMaxBytes).contains(size),
                  let data = try? Data(contentsOf: file) else { return nil }
            touch(file)
            let age = Date().timeIntervalSince(info.creationDate ?? .distantPast)
            return (data, age >= iconLifetime)
        }
    }

    static func saveIcon(_ data: Data, for url: URL) {
        writeData("icons/\(key(url.absoluteString))", data)
    }

    private static let iconLifetime: TimeInterval = 7 * 24 * 3600
    static let iconMaxBytes = 2 << 20

    private static let iconSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()

    static func fetchIcon(_ url: URL) async -> Data? {
        do {
            let (bytes, reply) = try await iconSession.bytes(from: url)
            defer { bytes.task.cancel() }
            guard let response = reply as? HTTPURLResponse, response.statusCode == 200,
                  let finalURL = response.url, isWebIcon(finalURL),
                  response.expectedContentLength <= Int64(iconMaxBytes) else { return nil }
            var data = Data()
            if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                guard data.count < iconMaxBytes else { return nil }
                data.append(byte)
            }
            return data.isEmpty ? nil : data
        } catch {
            return nil
        }
    }

    static func isWebIcon(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    static func rasterIcon(_ data: Data) async -> UIImage? {
        await onQueue {
            let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, noCache) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 192,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }
    }

    // MARK: Files

    private static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func read(_ path: String) async -> JSON? {
        await onQueue {
            let file = base.appendingPathComponent(path)
            guard let data = try? Data(contentsOf: file), let value = try? JSONDecoder().decode(JSON.self, from: data) else { return nil }
            touch(file)
            return value
        }
    }

    private static func write(_ path: String, _ value: JSON) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        writeData(path, data)
    }

    private static func writeData(_ path: String, _ data: Data) {
        queue.async {
            tidyOnce()
            let file = base.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return }
            let folder = path.components(separatedBy: "/").first ?? ""
            if let limit = limits[folder] { trim(base.appendingPathComponent(folder, isDirectory: true), limit) }
        }
    }

    private static func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    /// Marks a file as used, for `trim`.
    private static func touch(_ file: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    /// Drop the least recently used files until the folder is within its limits.
    private static func trim(_ folder: URL, _ limit: (files: Int, bytes: Int64)) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .totalFileAllocatedSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        var entries = files.map { file -> (url: URL, used: Date, size: Int64) in
            let values = try? file.resourceValues(forKeys: Set(keys))
            return (file, values?.contentModificationDate ?? .distantPast, Int64(values?.totalFileAllocatedSize ?? 0))
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard entries.count > limit.files || total > limit.bytes else { return }
        entries.sort { $0.used < $1.used }
        var count = entries.count
        for entry in entries where count > limit.files || total > limit.bytes {
            try? FileManager.default.removeItem(at: entry.url)
            count -= 1
            total -= entry.size
        }
    }

    private static var tidied = false

    /// Once per launch, on the queue: remove folders an older format wrote.
    private static func tidyOnce() {
        guard !tidied else { return }
        tidied = true
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent != format {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

/// Decoded artwork and in-flight requests are shared by discovery, installed and detail views.
@MainActor
final class PluginArtwork {
    static let shared = PluginArtwork()

    private let images = NSCache<NSString, UIImage>()
    private let failures = NSCache<NSString, NSDate>()
    private var loads: [String: Task<UIImage?, Never>] = [:]
    private var refreshes: [URL: Task<Void, Never>] = [:]
    private var svgRenderer: PluginSVGRenderer?

    private init() {
        images.countLimit = 300
        images.totalCostLimit = 16 << 20
        failures.countLimit = 300
    }

    func cached(_ source: String) -> UIImage? { images.object(forKey: Self.key(source)) }

    func load(_ source: String) async -> UIImage? {
        let key = Self.key(source)
        if let hit = images.object(forKey: key) { return hit }
        if let until = failures.object(forKey: key), until.timeIntervalSinceNow > 0 { return nil }
        let id = key as String
        if let task = loads[id] { return await task.value }
        let task = Task {
            defer { loads[id] = nil }
            let image = await read(source)
            if let image {
                remember(image, key: key)
            } else {
                failures.setObject(Date().addingTimeInterval(60) as NSDate, forKey: key)
            }
            return image
        }
        loads[id] = task
        return await task.value
    }

    private static func key(_ source: String) -> NSString {
        if source.utf8.count < 512 { return source as NSString }
        return SHA256.hash(data: Data(source.utf8)).description as NSString
    }

    private func read(_ source: String) async -> UIImage? {
        if let url = URL(string: source), PluginStoreCache.isWebIcon(url) {
            if let stored = await PluginStoreCache.storedIcon(url), let image = await decode(stored.data) {
                if stored.stale { refresh(url, source: source) }
                return image
            }
            return await download(url)
        }
        guard let data = Self.inlineData(source) else { return nil }
        return await decode(data)
    }

    private static func inlineData(_ source: String) -> Data? {
        guard source.utf8.count <= PluginStoreCache.iconMaxBytes * 3 + 128,
              let comma = source.firstIndex(of: ",") else { return nil }
        let header = source[..<comma]
        guard header.utf8.count <= 128 else { return nil }
        let parts = header.lowercased().split(separator: ";")
        guard let mediaType = parts.first, mediaType.hasPrefix("data:image/") else { return nil }
        let payload = String(source[source.index(after: comma)...])
        let data: Data?
        if parts.last == "base64" {
            data = Data(base64Encoded: payload.contains("%") ? payload.removingPercentEncoding ?? "" : payload)
        } else if mediaType == "data:image/svg+xml" {
            data = payload.removingPercentEncoding.map { Data($0.utf8) }
        } else {
            return nil
        }
        guard let data, (1...PluginStoreCache.iconMaxBytes).contains(data.count) else { return nil }
        return data
    }

    private func refresh(_ url: URL, source: String) {
        guard refreshes[url] == nil else { return }
        refreshes[url] = Task(priority: .utility) {
            defer { refreshes[url] = nil }
            if let image = await download(url) { remember(image, key: Self.key(source)) }
        }
    }

    private func download(_ url: URL) async -> UIImage? {
        guard let data = await PluginStoreCache.fetchIcon(url), let image = await decode(data) else { return nil }
        PluginStoreCache.saveIcon(data, for: url)
        return image
    }

    private func decode(_ data: Data) async -> UIImage? {
        if let image = await PluginStoreCache.rasterIcon(data) { return image }
        let header = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        guard header.contains("<svg") else { return nil }
        let renderer = svgRenderer ?? PluginSVGRenderer()
        svgRenderer = renderer
        return await renderer.image(data)
    }

    private func remember(_ image: UIImage, key: NSString) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? (192 * 192 * 4)
        images.setObject(image, forKey: key, cost: cost)
    }
}

/// Render SVG as an image in one isolated page. The list only holds the resulting bitmap.
@MainActor
private final class PluginSVGRenderer: NSObject, WKNavigationDelegate {
    private let view: WKWebView
    private var page: WKNavigation?
    private var ready = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        loadPage()
    }

    private func loadPage() {
        ready = false
        page = view.loadHTMLString("""
        <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:">
        """, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === page else { return }
        ready = true
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loadPage() }

    func image(_ data: Data) async -> UIImage? {
        do {
            for _ in 0..<40 where !ready { try await Task.sleep(for: .milliseconds(50)) }
            guard ready else { return nil }
            let png = try await view.callAsyncJavaScript("""
                const image = new Image();
                image.src = 'data:image/svg+xml;base64,' + source;
                await Promise.race([image.decode(), new Promise((_, reject) => setTimeout(reject, 2000))]);
                if (!image.naturalWidth || !image.naturalHeight) return null;
                const scale = 192 / Math.max(image.naturalWidth, image.naturalHeight);
                const canvas = document.createElement('canvas');
                canvas.width = Math.max(1, Math.round(image.naturalWidth * scale));
                canvas.height = Math.max(1, Math.round(image.naturalHeight * scale));
                canvas.getContext('2d').drawImage(image, 0, 0, canvas.width, canvas.height);
                return canvas.toDataURL('image/png').split(',')[1];
                """, arguments: ["source": data.base64EncodedString()], contentWorld: .page) as? String
            guard let png, let pixels = Data(base64Encoded: png) else { return nil }
            return await PluginStoreCache.rasterIcon(pixels)
        } catch {
            return nil
        }
    }
}
