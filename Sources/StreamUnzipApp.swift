import SwiftUI
import WebKit
import Compression

@main
struct StreamUnzipApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct DownloadRequestInfo: Identifiable {
    let id = UUID()
    let url: URL
    let cookieHeader: String
    let userAgent: String
    let referer: String?
}

struct ContentView: View {
    @State private var urlInput: String = ""
    @State private var showBrowserSheet: Bool = false
    @State private var browserURL: URL?

    @State private var isProcessing: Bool = false
    @State private var statusMessage: String = "Tempel link Gofile / ZIP lalu buka browser mini untuk klik Download"
    @State private var currentFileName: String = ""
    @State private var downloadedBytes: Int64 = 0
    @State private var extractedCount: Int = 0
    @State private var freeSpaceText: String = "-"

    @State private var savedItems: [SavedFolderItem] = []
    @State private var activeTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                // Storage Info Banner
                HStack {
                    Image(systemName: "internaldrive")
                        .foregroundStyle(.blue)
                    Text("Sisa Penyimpanan iPhone:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(freeSpaceText)
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)

                // URL Input Section
                VStack(alignment: .leading, spacing: 8) {
                    Text("Link Halaman Download (Gofile, MediaFire, dll) atau Direct ZIP")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("https://gofile.io/d/...", text: $urlInput)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)

                        Button("Paste") {
                            if let clip = UIPasteboard.general.string {
                                urlInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal)

                // Action Buttons
                HStack(spacing: 10) {
                    Button {
                        openInMiniBrowser()
                    } label: {
                        Label("Buka & Tangkap Download", systemImage: "safari")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isProcessing)

                    if isProcessing {
                        Button(role: .destructive) {
                            cancelExtraction()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title2)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal)

                // Live Extraction Progress Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if isProcessing {
                            ProgressView()
                                .scaleEffect(0.85)
                        }
                        Text(statusMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(isProcessing ? .primary : .secondary)
                            .lineLimit(2)
                    }

                    if isProcessing || downloadedBytes > 0 {
                        HStack {
                            Text("Terunduh: \(formatBytes(downloadedBytes))")
                            Spacer()
                            Text("File terekstrak: \(extractedCount)")
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                        if !currentFileName.isEmpty {
                            Text("Sedang menulis: \(currentFileName)")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)

                // Saved Folders List
                List {
                    Section {
                        if savedItems.isEmpty {
                            Text("Belum ada folder hasil ekstrak.\nHasil ekstrak otomatis muncul di aplikasi Files → On My iPhone → StreamUnzip")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(savedItems) { item in
                                HStack {
                                    Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                                        .foregroundStyle(item.isDirectory ? .blue : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .font(.subheadline.weight(.medium))
                                        Text(item.sizeText)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .onDelete(perform: deleteItems)
                        }
                    } header: {
                        HStack {
                            Text("Files → On My iPhone → StreamUnzip")
                            Spacer()
                            Button("Buka Files") {
                                openFilesApp()
                            }
                            .font(.caption.bold())
                            .textCase(nil)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .navigationTitle("StreamUnzip")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                refreshAll()
            }
            .sheet(isPresented: $showBrowserSheet) {
                if let targetURL = browserURL {
                    DownloadInterceptorSheet(initialURL: targetURL) { intercepted in
                        showBrowserSheet = false
                        startStreamingExtraction(requestInfo: intercepted)
                    }
                }
            }
        }
    }

    private var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func openInMiniBrowser() {
        var raw = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "https://" + raw
        }
        guard let url = URL(string: raw) else {
            statusMessage = "Format link tidak valid."
            return
        }
        browserURL = url
        showBrowserSheet = true
    }

    private func startStreamingExtraction(requestInfo: DownloadRequestInfo) {
        activeTask?.cancel()
        isProcessing = true
        downloadedBytes = 0
        extractedCount = 0
        currentFileName = ""
        statusMessage = "Menghubungkan ke server & mulai streaming extract..."
        UIApplication.shared.isIdleTimerDisabled = true

        activeTask = Task {
            defer {
                Task { @MainActor in
                    UIApplication.shared.isIdleTimerDisabled = false
                    isProcessing = false
                    refreshAll()
                }
            }

            do {
                let extractor = StreamingZipExtractor()
                let totalFiles = try await extractor.downloadAndExtract(
                    requestInfo: requestInfo,
                    to: documentsDirectory
                ) { bytesDown, fileName, count in
                    Task { @MainActor in
                        self.downloadedBytes = bytesDown
                        self.currentFileName = fileName
                        self.extractedCount = count
                        self.statusMessage = "Mengunduh & langsung mengekstrak (0 byte ZIP)..."
                    }
                }

                await MainActor.run {
                    self.currentFileName = ""
                    self.statusMessage = "Selesai! \(totalFiles) file berhasil diekstrak langsung ke folder Files."
                    self.urlInput = ""
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.currentFileName = ""
                    self.statusMessage = "Proses dibatalkan."
                }
            } catch {
                await MainActor.run {
                    self.currentFileName = ""
                    self.statusMessage = "Gagal: \(error.localizedDescription)"
                }
            }
        }
    }

    private func cancelExtraction() {
        activeTask?.cancel()
        activeTask = nil
    }

    private func refreshAll() {
        updateFreeSpace()
        loadSavedItems()
    }

    private func updateFreeSpace() {
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let freeSize = attrs[.systemFreeSize] as? Int64 {
            freeSpaceText = formatBytes(freeSize)
        }
    }

    private func loadSavedItems() {
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: documentsDirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            savedItems = urls.map { url in
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let size = directorySize(url: url)
                return SavedFolderItem(
                    url: url,
                    name: url.lastPathComponent,
                    isDirectory: isDir,
                    sizeText: formatBytes(size)
                )
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            savedItems = []
        }
    }

    private func deleteItems(at offsets: IndexSet) {
        for idx in offsets {
            try? FileManager.default.removeItem(at: savedItems[idx].url)
        }
        refreshAll()
    }

    private func openFilesApp() {
        let path = documentsDirectory.path
        if let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let filesURL = URL(string: "shareddocuments://\(encoded)") {
            UIApplication.shared.open(filesURL)
        }
    }

    private func directorySize(url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) else {
            let single = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return Int64(single)
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]),
               values.isDirectory != true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

struct SavedFolderItem: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let isDirectory: Bool
    let sizeText: String
}

// MARK: - Mini Safari WebView Download Interceptor

struct DownloadInterceptorSheet: View {
    let initialURL: URL
    let onInterceptDownload: (DownloadRequestInfo) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentPageTitle: String = "Memuat halaman..."
    @State private var currentURLString: String = ""
    @State private var isLoading: Bool = true
    @State private var webViewRef: WKWebView?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap.fill")
                        .foregroundStyle(.blue)
                    Text("Tekan tombol Download di halaman web. Proses ekstrak otomatis dimulai saat file ditangkap.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground))

                if isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                }

                WebViewContainer(
                    initialURL: initialURL,
                    onTitleChange: { title in currentPageTitle = title },
                    onURLChange: { url in currentURLString = url },
                    onLoadingChange: { loading in isLoading = loading },
                    onWebViewCreated: { wv in webViewRef = wv },
                    onInterceptDownload: { info in
                        onInterceptDownload(info)
                    }
                )
            }
            .navigationTitle(currentPageTitle.isEmpty ? "Browser Mini" : currentPageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Tutup") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            webViewRef?.reload()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }

                        Button("Pakai URL Ini") {
                            captureCurrentURLManually()
                        }
                        .font(.caption.bold())
                    }
                }
            }
        }
    }

    private func captureCurrentURLManually() {
        guard let wv = webViewRef, let url = wv.url else { return }
        wv.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            let ua = wv.value(forKey: "userAgent") as? String ?? defaultMobileSafariUA
            onInterceptDownload(
                DownloadRequestInfo(
                    url: url,
                    cookieHeader: cookieHeader,
                    userAgent: ua,
                    referer: url.absoluteString
                )
            )
        }
    }
}

private let defaultMobileSafariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

struct WebViewContainer: UIViewRepresentable {
    let initialURL: URL
    let onTitleChange: (String) -> Void
    let onURLChange: (String) -> Void
    let onLoadingChange: (Bool) -> Void
    let onWebViewCreated: (WKWebView) -> Void
    let onInterceptDownload: (DownloadRequestInfo) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = defaultMobileSafariUA
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true

        DispatchQueue.main.async {
            onWebViewCreated(webView)
        }

        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let parent: WebViewContainer
        private var lastPageURL: String?
        private var didIntercept = false

        init(_ parent: WebViewContainer) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.onLoadingChange(true)
            if let url = webView.url?.absoluteString {
                parent.onURLChange(url)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onLoadingChange(false)
            parent.onTitleChange(webView.title ?? "Browser Mini")
            if let url = webView.url?.absoluteString {
                lastPageURL = url
                parent.onURLChange(url)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.onLoadingChange(false)
        }

        // Handle target="_blank" or popup links in the same WebView
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        // Intercept explicit <a download> actions
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url {
                let lowerPath = url.path.lowercased()
                if navigationAction.shouldPerformDownload || lowerPath.hasSuffix(".zip") {
                    triggerInterception(webView: webView, downloadURL: url)
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }

        // Intercept server responses that trigger a file download (Content-Disposition: attachment or binary/zip MIME)
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            guard let url = navigationResponse.response.url else {
                decisionHandler(.allow)
                return
            }

            let mime = (navigationResponse.response.mimeType ?? "").lowercased()
            let lowerPath = url.path.lowercased()
            var isAttachment = false

            if let httpResp = navigationResponse.response as? HTTPURLResponse {
                let disposition = (httpResp.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased()
                if disposition.contains("attachment") {
                    isAttachment = true
                }
            }

            let isZipMime = mime.contains("zip") || mime == "application/octet-stream" || mime == "application/x-compress"
            let shouldIntercept = isAttachment || isZipMime || !navigationResponse.canShowMIMEType || lowerPath.hasSuffix(".zip")

            if shouldIntercept {
                triggerInterception(webView: webView, downloadURL: url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }

        private func triggerInterception(webView: WKWebView, downloadURL: URL) {
            guard !didIntercept else { return }
            didIntercept = true

            let referer = lastPageURL ?? webView.url?.absoluteString
            let ua = webView.customUserAgent ?? defaultMobileSafariUA

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self = self else { return }
                let cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                let info = DownloadRequestInfo(
                    url: downloadURL,
                    cookieHeader: cookieHeader,
                    userAgent: ua,
                    referer: referer
                )
                DispatchQueue.main.async {
                    self.parent.onInterceptDownload(info)
                }
            }
        }
    }
}

// MARK: - Streaming ZIP & ZIP64 Engine (0 Byte ZIP Stored on Disk)

final class StreamingZipExtractor: NSObject, URLSessionDataDelegate {
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var downloadedBytes: Int64 = 0

    func downloadAndExtract(
        requestInfo: DownloadRequestInfo,
        to destinationRoot: URL,
        onProgress: @escaping (Int64, String, Int) -> Void
    ) async throws -> Int {
        downloadedBytes = 0

        var request = URLRequest(url: requestInfo.url)
        request.setValue(requestInfo.userAgent, forHTTPHeaderField: "User-Agent")
        if !requestInfo.cookieHeader.isEmpty {
            request.setValue(requestInfo.cookieHeader, forHTTPHeaderField: "Cookie")
        }
        if let referer = requestInfo.referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6 // Up to 6 hours for huge files

        let stream = AsyncThrowingStream<Data, Error> { continuation in
            self.continuation = continuation
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            let task = session.dataTask(with: request)
            continuation.onTermination = { _ in
                task.cancel()
                session.invalidateAndCancel()
            }
            task.resume()
        }

        let reader = ChunkByteReader(stream: stream)
        var extractedFileCount = 0

        while true {
            try Task.checkCancellation()

            guard let sigData = try await reader.readExactly(4) else { break }
            let signature = sigData.readUInt32LE(at: 0)

            // Central Directory (0x02014b50), ZIP64 EOCD (0x06064b50), or EOCD (0x06054b50) = all entries done
            if signature == 0x02014b50 || signature == 0x06064b50 || signature == 0x06054b50 {
                break
            }

            guard signature == 0x04034b50 else {
                if extractedFileCount == 0 {
                    throw NSError(domain: "StreamZip", code: -1, userInfo: [
                        NSLocalizedDescriptionKey: "Link yang tertangkap bukan file .zip (kemungkinan halaman web/HTML)."
                    ])
                }
                break
            }

            guard let header = try await reader.readExactly(26) else {
                throw NSError(domain: "StreamZip", code: -2, userInfo: [
                    NSLocalizedDescriptionKey: "Header file ZIP terpotong."
                ])
            }

            let versionNeeded = header.readUInt16LE(at: 0)
            let flags = header.readUInt16LE(at: 2)
            let method = header.readUInt16LE(at: 4)
            let compressedSize32 = header.readUInt32LE(at: 14)
            let uncompressedSize32 = header.readUInt32LE(at: 18)
            let nameLength = Int(header.readUInt16LE(at: 22))
            let extraLength = Int(header.readUInt16LE(at: 24))

            guard let nameData = try await reader.readExactly(nameLength) else {
                throw NSError(domain: "StreamZip", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "Gagal membaca nama file di dalam ZIP."
                ])
            }
            let rawPath = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? "file_\(extractedFileCount)"

            var compressedSize64 = UInt64(compressedSize32)
            var uncompressedSize64 = UInt64(uncompressedSize32)
            var isZip64 = versionNeeded >= 45 || compressedSize32 == 0xFFFF_FFFF || uncompressedSize32 == 0xFFFF_FFFF

            if extraLength > 0 {
                guard let extraData = try await reader.readExactly(extraLength) else {
                    throw NSError(domain: "StreamZip", code: -4, userInfo: [
                        NSLocalizedDescriptionKey: "Gagal membaca ZIP extra field."
                    ])
                }
                if let zip64Sizes = parseZip64ExtraField(
                    extraData: extraData,
                    needUncompressed: uncompressedSize32 == 0xFFFF_FFFF,
                    needCompressed: compressedSize32 == 0xFFFF_FFFF
                ) {
                    isZip64 = true
                    if let u = zip64Sizes.uncompressed { uncompressedSize64 = u }
                    if let c = zip64Sizes.compressed { compressedSize64 = c }
                }
            }

            // Sanitize relative path
            let safeRelativePath = rawPath
                .split(separator: "/")
                .filter { $0 != ".." && $0 != "." && !$0.isEmpty }
                .joined(separator: "/")

            if safeRelativePath.isEmpty {
                continue
            }

            let targetURL = destinationRoot.appendingPathComponent(safeRelativePath)
            onProgress(downloadedBytes, targetURL.lastPathComponent, extractedFileCount)

            if rawPath.hasSuffix("/") {
                try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: targetURL.path, contents: nil)
            let fileHandle = try FileHandle(forWritingTo: targetURL)
            defer { try? fileHandle.close() }

            if method == 0 {
                // Method 0: Stored (uncompressed)
                var remaining = compressedSize64
                while remaining > 0 {
                    try Task.checkCancellation()
                    let chunkSize = Int(min(remaining, 131_072)) // 128 KB chunks
                    guard let chunk = try await reader.readExactly(chunkSize) else {
                        throw NSError(domain: "StreamZip", code: -5, userInfo: [
                            NSLocalizedDescriptionKey: "Koneksi terputus saat mengunduh \(targetURL.lastPathComponent)."
                        ])
                    }
                    try fileHandle.write(contentsOf: chunk)
                    remaining -= UInt64(chunk.count)
                    onProgress(downloadedBytes, targetURL.lastPathComponent, extractedFileCount)
                }
            } else if method == 8 {
                // Method 8: Deflate streaming decompression in RAM
                try await decompressDeflateStream(
                    reader: reader,
                    into: fileHandle,
                    fileName: targetURL.lastPathComponent,
                    extractedCount: extractedFileCount,
                    onProgress: onProgress
                )
            } else {
                throw NSError(domain: "StreamZip", code: -6, userInfo: [
                    NSLocalizedDescriptionKey: "Metode kompresi ZIP (\(method)) tidak didukung."
                ])
            }

            // Handle Data Descriptor if bit 3 of general purpose flags is set
            if (flags & 0x0008) != 0 {
                guard let peek = try await reader.readExactly(4) else {
                    throw NSError(domain: "StreamZip", code: -7, userInfo: [
                        NSLocalizedDescriptionKey: "Data descriptor ZIP terpotong."
                    ])
                }
                let hasSignature = peek.readUInt32LE(at: 0) == 0x08074b50
                let remainingDescriptorBytes: Int
                if isZip64 {
                    // CRC32 (4) + Compressed64 (8) + Uncompressed64 (8) = 20 bytes after signature (or 16 if peek was CRC32)
                    remainingDescriptorBytes = hasSignature ? 20 : 16
                } else {
                    // CRC32 (4) + Compressed32 (4) + Uncompressed32 (4) = 12 bytes after signature (or 8 if peek was CRC32)
                    remainingDescriptorBytes = hasSignature ? 12 : 8
                }
                _ = try await reader.readExactly(remainingDescriptorBytes)
            }

            extractedFileCount += 1
            onProgress(downloadedBytes, targetURL.lastPathComponent, extractedFileCount)
        }

        continuation?.finish()
        return extractedFileCount
    }

    private func parseZip64ExtraField(
        extraData: Data,
        needUncompressed: Bool,
        needCompressed: Bool
    ) -> (uncompressed: UInt64?, compressed: UInt64?)? {
        var idx = 0
        while idx + 4 <= extraData.count {
            let headerID = extraData.readUInt16LE(at: idx)
            let dataSize = Int(extraData.readUInt16LE(at: idx + 2))
            idx += 4
            guard idx + dataSize <= extraData.count else { break }

            if headerID == 0x0001 {
                var fieldOffset = idx
                var uSize: UInt64?
                var cSize: UInt64?
                if needUncompressed, fieldOffset + 8 <= idx + dataSize {
                    uSize = extraData.readUInt64LE(at: fieldOffset)
                    fieldOffset += 8
                }
                if needCompressed, fieldOffset + 8 <= idx + dataSize {
                    cSize = extraData.readUInt64LE(at: fieldOffset)
                    fieldOffset += 8
                }
                return (uSize, cSize)
            }
            idx += dataSize
        }
        return nil
    }

    private func decompressDeflateStream(
        reader: ChunkByteReader,
        into fileHandle: FileHandle,
        fileName: String,
        extractedCount: Int,
        onProgress: @escaping (Int64, String, Int) -> Void
    ) async throws {
        let dummyPtr = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummyPtr.deallocate() }

        var stream = compression_stream(
            dst_ptr: dummyPtr,
            dst_size: 0,
            src_ptr: dummyPtr,
            src_size: 0,
            state: nil
        )

        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw NSError(domain: "StreamZip", code: -8, userInfo: [
                NSLocalizedDescriptionKey: "Gagal menginisialisasi dekompresor."
            ])
        }
        defer { compression_stream_destroy(&stream) }

        var inBuffer = Data()
        var outBuffer = Data(count: 131_072) // 128 KB output buffer
        var status = COMPRESSION_STATUS_OK
        var lastUIUpdateBytes: Int64 = 0

        while status == COMPRESSION_STATUS_OK {
            try Task.checkCancellation()

            if inBuffer.isEmpty {
                guard let more = try await reader.readUpTo(131_072), !more.isEmpty else {
                    break
                }
                inBuffer.append(more)
            }

            let consumed: Int = try inBuffer.withUnsafeBytes { rawIn in
                guard let inBase = rawIn.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                stream.src_ptr = inBase
                stream.src_size = rawIn.count

                return try outBuffer.withUnsafeMutableBytes { rawOut in
                    guard let outBase = rawOut.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    stream.dst_ptr = outBase
                    stream.dst_size = rawOut.count

                    status = compression_stream_process(&stream, 0)
                    let produced = rawOut.count - stream.dst_size
                    if produced > 0 {
                        try fileHandle.write(contentsOf: Data(bytes: outBase, count: produced))
                    }
                    return rawIn.count - stream.src_size
                }
            }

            if consumed > 0 {
                inBuffer.removeFirst(consumed)
            }

            if downloadedBytes - lastUIUpdateBytes >= 1_048_576 {
                lastUIUpdateBytes = downloadedBytes
                onProgress(downloadedBytes, fileName, extractedCount)
            }

            if status == COMPRESSION_STATUS_ERROR {
                throw NSError(domain: "StreamZip", code: -9, userInfo: [
                    NSLocalizedDescriptionKey: "Data kompresi ZIP rusak pada file \(fileName)."
                ])
            }
        }

        if !inBuffer.isEmpty {
            reader.prepend(inBuffer)
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let httpResp = response as? HTTPURLResponse, !(200...299).contains(httpResp.statusCode) {
            completionHandler(.cancel)
            continuation?.finish(throwing: NSError(domain: "StreamZip", code: httpResp.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Server menolak permintaan (HTTP \(httpResp.statusCode))."
            ]))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        downloadedBytes += Int64(data.count)
        continuation?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            continuation?.finish(throwing: error)
        } else {
            continuation?.finish()
        }
    }
}

final class ChunkByteReader {
    private var iterator: AsyncThrowingStream<Data, Error>.AsyncIterator
    private var buffer = Data()
    private var isEOF = false

    init(stream: AsyncThrowingStream<Data, Error>) {
        self.iterator = stream.makeAsyncIterator()
    }

    func prepend(_ data: Data) {
        buffer.insert(contentsOf: data, at: buffer.startIndex)
    }

    func readExactly(_ count: Int) async throws -> Data? {
        while buffer.count < count && !isEOF {
            if let chunk = try await iterator.next() {
                buffer.append(chunk)
            } else {
                isEOF = true
            }
        }
        guard buffer.count >= count else { return nil }
        let result = buffer.prefix(count)
        buffer.removeFirst(count)
        return Data(result)
    }

    func readUpTo(_ maxCount: Int) async throws -> Data? {
        if buffer.isEmpty && !isEOF {
            if let chunk = try await iterator.next() {
                buffer.append(chunk)
            } else {
                isEOF = true
            }
        }
        guard !buffer.isEmpty else { return nil }
        let take = min(buffer.count, maxCount)
        let result = buffer.prefix(take)
        buffer.removeFirst(take)
        return Data(result)
    }
}

extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        let i = startIndex + offset
        return UInt16(self[i]) | (UInt16(self[i + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        let i = startIndex + offset
        return UInt32(self[i])
            | (UInt32(self[i + 1]) << 8)
            | (UInt32(self[i + 2]) << 16)
            | (UInt32(self[i + 3]) << 24)
    }

    func readUInt64LE(at offset: Int) -> UInt64 {
        let low = UInt64(readUInt32LE(at: offset))
        let high = UInt64(readUInt32LE(at: offset + 4))
        return low | (high << 32)
    }
}
