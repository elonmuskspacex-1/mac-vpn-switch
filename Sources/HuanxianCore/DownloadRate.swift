import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct DownloadSample: Equatable {
    public var client: String
    public var bytes: Int
    public var seconds: Double
    public var bytesPerSecond: Double?
    public var error: String?

    public init(client: String, bytes: Int, seconds: Double, bytesPerSecond: Double?, error: String?) {
        self.client = client
        self.bytes = bytes
        self.seconds = seconds
        self.bytesPerSecond = bytesPerSecond
        self.error = error
    }
}

public protocol DownloadMeasuring: AnyObject {
    func measure(client: String, host: String, port: Int, proxyProtocol: ProxyProtocol) -> DownloadSample
}

public enum DownloadRate {
    /// Small Cloudflare payload. The request stops at the byte cap or the time cap, whichever comes first.
    public static let targetURL = "https://speed.cloudflare.com/__down?bytes=1500000"
    public static let byteLimit = 1_500_000
    public static let timeLimit: TimeInterval = 3
    public static let proxyHost = "127.0.0.1"

    public static func accepts(host: String) -> Bool {
        host == proxyHost
    }

    public static func bytesPerSecond(bytes: Int, seconds: Double) -> Double? {
        guard bytes > 0, seconds > 0 else { return nil }
        return Double(bytes) / seconds
    }

    /// `12.4 MB/s` at or above 1 MB/s, otherwise a whole number of KB/s. Missing or failed stays empty.
    public static func format(_ bytesPerSecond: Double?) -> String {
        guard let rate = bytesPerSecond, rate > 0 else { return "—" }
        if rate >= 1_000_000 {
            return String(format: "%.1f MB/s", rate / 1_000_000)
        }
        let kilobytes = max(1, Int((rate / 1000).rounded()))
        return "\(kilobytes) KB/s"
    }
}

/// Downloads through one local proxy. It does not change the system proxy and does not switch lines.
public final class ProxyDownloadMeasurer: NSObject, DownloadMeasuring, URLSessionDataDelegate {
    private let lock = NSLock()
    private var received = 0
    private var finished = false
    private var failure: String?
    private let done = DispatchSemaphore(value: 0)

    public override init() {
        super.init()
    }

    public func measure(client: String, host: String, port: Int, proxyProtocol: ProxyProtocol) -> DownloadSample {
        guard DownloadRate.accepts(host: host) else {
            return DownloadSample(client: client, bytes: 0, seconds: 0, bytesPerSecond: nil, error: "下载测速只走 127.0.0.1")
        }
        guard (1...65535).contains(port), let url = URL(string: DownloadRate.targetURL) else {
            return DownloadSample(client: client, bytes: 0, seconds: 0, bytesPerSecond: nil, error: "代理端口无效")
        }
        reset()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = DownloadRate.timeLimit
        config.timeoutIntervalForResource = DownloadRate.timeLimit
        switch proxyProtocol {
        case .http:
            config.connectionProxyDictionary = [
                "HTTPEnable": 1,
                "HTTPProxy": DownloadRate.proxyHost,
                "HTTPPort": port,
                "HTTPSEnable": 1,
                "HTTPSProxy": DownloadRate.proxyHost,
                "HTTPSPort": port,
            ]
        case .socks:
            config.connectionProxyDictionary = [
                "SOCKSEnable": 1,
                "SOCKSProxy": DownloadRate.proxyHost,
                "SOCKSPort": port,
            ]
        }
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let started = Date()
        let task = session.dataTask(with: url)
        task.resume()
        DispatchQueue.global().asyncAfter(deadline: .now() + DownloadRate.timeLimit) { [weak self] in
            task.cancel()
            self?.finish(nil)
        }
        _ = done.wait(timeout: .now() + DownloadRate.timeLimit + 1)
        session.invalidateAndCancel()
        let elapsed = max(Date().timeIntervalSince(started), 0.001)
        let snapshot = snapshot()
        let rate = DownloadRate.bytesPerSecond(bytes: snapshot.bytes, seconds: elapsed)
        if snapshot.bytes <= 0 {
            return DownloadSample(client: client, bytes: 0, seconds: elapsed, bytesPerSecond: nil, error: snapshot.error ?? "下载测速没有收到数据")
        }
        return DownloadSample(client: client, bytes: snapshot.bytes, seconds: elapsed, bytesPerSecond: rate, error: nil)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        received += data.count
        let over = received >= DownloadRate.byteLimit
        lock.unlock()
        if over {
            dataTask.cancel()
            finish(nil)
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, (error as NSError).code != NSURLErrorCancelled {
            finish(error.localizedDescription)
        } else {
            finish(nil)
        }
    }

    private func reset() {
        lock.lock()
        received = 0
        finished = false
        failure = nil
        lock.unlock()
    }

    private func finish(_ message: String?) {
        lock.lock()
        if let message, failure == nil { failure = message }
        let already = finished
        finished = true
        lock.unlock()
        if !already { done.signal() }
    }

    private func snapshot() -> (bytes: Int, error: String?) {
        lock.lock()
        defer { lock.unlock() }
        return (min(received, DownloadRate.byteLimit), failure)
    }
}
