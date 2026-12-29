//
//  WebsiteScreenshotManager.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import Foundation
import WebKit
import SwiftData
import AppKit

/// WebKit's on-disk cache (pages, scripts, fonts) for the in-app browser.
/// Cookies and logins are kept when it is cleared.
enum WebCache {
    static var directory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let bundle = Bundle.main.bundleIdentifier ?? "magpie"
        return caches.appendingPathComponent(bundle, isDirectory: true)
            .appendingPathComponent("WebKit", isDirectory: true)
    }

    static func clear() async {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeOfflineWebApplicationCache
        ]
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }
}

/// Everything Magpie can rebuild on its own: thumbnails and the web page
/// cache. The user's files, cookies and logins are never touched.
enum AppCache {
    static func clear() async {
        await ImageCache.shared.clearAll()
        await WebCache.clear()
    }
}

@MainActor
@Observable
final class WebsiteScreenshotManager {
    static let shared = WebsiteScreenshotManager()
    
    /// Links whose picture is on its way; their cards say so.
    private(set) var capturing: Set<UUID> = []

    @ObservationIgnored private var activeTasks: [UUID: ScreenshotTask] = [:]
    @ObservationIgnored private var pendingAssets: [(UUID, URL, ModelContext)] = []
    private let maxConcurrent = 2 // Limit WKWebViews to prevent memory spikes
    
    private init() {}

    /// A link whose picture failed: nothing came, and nothing is on its way.
    func isMissing(for asset: AssetItem) -> Bool {
        asset.assetType == .webLink && asset.relativeFilePath.isEmpty && !capturing.contains(asset.id)
    }

    func generateScreenshot(for asset: AssetItem, in context: ModelContext) {
        guard asset.assetType == .webLink else { return }
        // Only generate if we don't have a relativeFilePath yet
        guard asset.relativeFilePath.isEmpty else { return }
        guard let url = URL(string: asset.sourceURL) else { return }
        
        let assetID = asset.id
        
        // Check if there is already an active task for this asset
        if activeTasks[assetID] != nil {
            return
        }
        
        // Check if the asset is already in the pending queue
        if pendingAssets.contains(where: { $0.0 == assetID }) {
            return
        }
        
        capturing.insert(assetID)

        // Queue if at capacity
        if activeTasks.count >= maxConcurrent {
            pendingAssets.append((assetID, url, context))
            return
        }
        
        startTask(for: assetID, url: url, in: context)
    }
    
    private func startTask(for assetID: UUID, url: URL, in context: ModelContext) {
        let task = ScreenshotTask(url: url, assetID: assetID) { [weak self] nsImage in
            guard let self = self else { return }
            self.activeTasks.removeValue(forKey: assetID)
            
            // Process next pending task
            self.processPending()
            
            guard let nsImage = nsImage else {
                self.capturing.remove(assetID)
                return
            }
            
            // Save image to sandbox
            let filename = "web_\(assetID.uuidString).jpg"
            let destinationURL = FileManagerHelper.assetsDirectory.appendingPathComponent(filename)
            
            let size = nsImage.size
            let tiffData = nsImage.tiffRepresentation
            
            Task.detached {
                if let tiffData = tiffData,
                   let bitmapRep = NSBitmapImageRep(data: tiffData),
                   let jpegData = bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
                    do {
                        try jpegData.write(to: destinationURL)
                        
                        await MainActor.run {
                            let descriptor = FetchDescriptor<AssetItem>(predicate: #Predicate { $0.id == assetID })
                            if let fetchedAsset = try? context.fetch(descriptor).first {
                                fetchedAsset.relativeFilePath = filename
                                fetchedAsset.imageWidth = Double(size.width)
                                fetchedAsset.imageHeight = Double(size.height)
                                try? context.save()
                            }
                        }
                    } catch {
                        // Silently fail
                    }
                }
                await MainActor.run { _ = self.capturing.remove(assetID) }
            }
        }
        
        activeTasks[assetID] = task
        task.start()
    }
    
    private func processPending() {
        while activeTasks.count < maxConcurrent, !pendingAssets.isEmpty {
            let (assetID, url, context) = pendingAssets.removeFirst()
            // Verify asset still exists and doesn't have a path
            let descriptor = FetchDescriptor<AssetItem>(predicate: #Predicate { $0.id == assetID })
            if let asset = try? context.fetch(descriptor).first, asset.relativeFilePath.isEmpty {
                startTask(for: assetID, url: url, in: context)
            } else {
                capturing.remove(assetID)
            }
        }
    }
}

@MainActor
private final class ScreenshotTask: NSObject, WKNavigationDelegate {
    let url: URL
    let assetID: UUID
    let completion: (NSImage?) -> Void
    
    private var webView: WKWebView?
    private var timeoutWorkItem: DispatchWorkItem?
    private var hasFinished = false
    /// Something of the page is there to be pictured.
    private var hasContent = false
    
    init(url: URL, assetID: UUID, completion: @escaping (NSImage?) -> Void) {
        self.url = url
        self.assetID = assetID
        self.completion = completion
    }
    
    func start() {
        let config = WKWebViewConfiguration()
        // One-shot capture: keep nothing on disk, the page is never reopened here.
        config.websiteDataStore = .nonPersistent()
        // Default size of 1280x800 for the snapshot rendering
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        webView.navigationDelegate = self
        self.webView = webView
        
        // Timeout after 15 seconds
        let timeoutWork = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard !self.hasFinished else { return }
            // Many pages never stop loading (ads, trackers) but look complete long before.
            if self.hasContent { self.takeSnapshot() }
            DispatchQueue.main.asyncAfter(deadline: .now() + (self.hasContent ? 3 : 0)) {
                self.finish(with: nil)   // nothing, if the picture has come
            }
        }
        self.timeoutWorkItem = timeoutWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeoutWork)
        
        webView.load(URLRequest(url: url))
    }
    
    private func finish(with image: NSImage?) {
        guard !hasFinished else { return }
        hasFinished = true
        
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        webView?.navigationDelegate = nil
        webView = nil
        completion(image)
    }
    
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Wait 1.5 seconds to make sure Javascript and CSS layout are fully loaded and settled
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.takeSnapshot()
        }
    }

    private func takeSnapshot() {
        guard let webView, !hasFinished else { return }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: 1280, height: 800)
        webView.takeSnapshot(with: config) { image, error in
            if let error {
                print("Error taking web view snapshot: \(error.localizedDescription)")
                self.finish(with: nil)
            } else {
                self.finish(with: image)
            }
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { hasContent = true }

    /// The page sent the browser elsewhere before it was done: that page follows.
    private func isRedirect(_ error: Error) -> Bool { (error as NSError).code == NSURLErrorCancelled }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !isRedirect(error) else { return }
        print("Web view load failed: \(error.localizedDescription)")
        finish(with: nil)
    }
    
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !isRedirect(error) else { return }
        print("Web view provisional load failed: \(error.localizedDescription)")
        finish(with: nil)
    }
}
