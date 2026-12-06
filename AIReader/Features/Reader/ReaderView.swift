import SwiftUI
import PDFKit
import ReaderCore

private enum ReaderMode: String, CaseIterable, Identifiable {
    case text = "文本", original = "原文"
    var id: String { rawValue }
}

@MainActor
struct ReaderView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let documentID: UUID
    @State private var mode: ReaderMode = .original
    @State private var query = ""
    @State private var matchCount = 0
    @State private var searching = false
    @State private var searchSession = PDFSearchSession()
    @State private var showingFind = false
    @State private var showingBookmarks = false
    @State private var showingAppearance = false
    @State private var showingRename = false
    @State private var showingPDFUnlock = false
    @State private var pdfPassword = ""
    @State private var pdfUnlockError: String?
    @State private var renameText = ""
    @State private var pdfPage = 0
    @State private var textProgress = 0.0
    @State private var saveTask: Task<Void, Never>?
    @State private var pdfDocument: PDFDocument?
    @State private var pdfView: PDFView?
    @State private var originalURL: URL?
    @State private var exportedTextURL: URL?
    @State private var exportingText = false
    @State private var pdfOpenFailed = false
    @State private var hasLoaded = false
    @State private var textIndex = PDFTextIndex(pageTexts: [])
    @State private var textParagraphs: [String] = []
    @State private var textBlocks: [ReadingTextBlock] = []
    @State private var thumbnails: PDFThumbnailProvider?
    @State private var outline: [OutlineEntry] = []
    @State private var currentParagraph = 0
    @State private var locateSpeechRequest = 0

    private var document: ReaderDocument? { store.document(documentID) }
    private var isPDF: Bool { document?.kind == .pdf }

    var body: some View {
        Group {
            if let document {
                VStack(spacing: 0) {
                    header(document)
                    if isPDF { Picker("阅读模式", selection: $mode) { ForEach(ReaderMode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 10) }
                    if showingFind { findBar(document) }
                    if !hasLoaded { ProgressView("打开资料…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else if isPDF { pdfContent(document) }
                    else { textContent(document) }
                    ReaderPlaybackBar(document: document, startingParagraph: isPDF ? textIndex.readingParagraph(on: pdfPage, preferred: currentParagraph) : currentParagraph, locateReading: locateReading)
                        .disabled(!hasLoaded)
                    if isPDF { PDFSpeechPageFollower(document: document, index: textIndex, page: $pdfPage, pdfView: pdfView, locateRequest: locateSpeechRequest) }
                }
                .background(AppTheme.background.ignoresSafeArea())
                .toolbar(.hidden, for: .tabBar)
                .toolbar(.hidden, for: .navigationBar)
                .task(id: document.contentRevision) { await loadDocument(document) }
                .onChange(of: textProgress) { _, value in if hasLoaded { savePosition(progress: value) } }
                .onChange(of: pdfPage) { _, value in
                    guard hasLoaded else { return }
                    if isPDF {
                        alignParagraphWithPage()
                        textProgress = Double(value + 1) / Double(max(document.pageTexts.count, 1))
                    }
                    savePosition(page: value)
                }
                .onChange(of: showingFind) { _, visible in
                    if !visible { searchSession.cancel(); searching = false }
                }
                .onDisappear { saveNow(); searchSession.cancel(); pdfPassword = ""; pdfView?.document = nil; pdfView = nil; pdfDocument = nil; thumbnails = nil; outline = [] }
                .onChange(of: showingBookmarks) { _, visible in
                    // Walk the outline once per presentation, not on every view update.
                    if visible { outline = pdfDocument?.outlineRoot.map(outlineEntries) ?? [] }
                }
                .onChange(of: scenePhase) { _, phase in if phase != .active { saveNow() } }
                .sheet(isPresented: $showingAppearance) {
                    NavigationStack { ReadingAppearanceSheet().toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { showingAppearance = false }.frame(minWidth: 44, minHeight: 44) } } }
                }
                .sheet(isPresented: $showingBookmarks) { bookmarkSheet(document) }
                .alert("重命名", isPresented: $showingRename) {
                    TextField("名称", text: $renameText)
                    Button("取消", role: .cancel) {}
                    Button("保存") { Task { await renameDocument() } }
                }
                .alert("解锁 PDF", isPresented: $showingPDFUnlock) {
                    SecureField("PDF 密码", text: $pdfPassword)
                    Button("取消", role: .cancel) {}
                    Button("解锁") { unlockPDF() }
                } message: { Text(pdfUnlockError ?? "密码只在本次阅读期间使用。") }
            } else {
                ContentUnavailableView("资料不存在", systemImage: "doc.questionmark")
            }
        }
    }

    private func header(_ document: ReaderDocument) -> some View {
        HStack(spacing: 8) {
            Button { saveNow(); dismiss() } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("返回").accessibilityIdentifier("reader.back")
            VStack(alignment: .leading, spacing: 2) {
                Text(document.title).font(.headline).lineLimit(1)
                Text("\(document.kind.label) · \(document.language)").font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            Spacer(minLength: 4)
            Button { showingFind.toggle() } label: { Image(systemName: "magnifyingglass").frame(width: 44, height: 44) }.accessibilityLabel("查找").accessibilityIdentifier("reader.find")
            Button { showingAppearance = true } label: { Image(systemName: "textformat.size").frame(width: 44, height: 44) }.accessibilityLabel("阅读设置").accessibilityIdentifier("reader.appearance")
            Menu {
                Button("目录与书签", systemImage: "list.bullet") { showingBookmarks = true }
                Button("添加书签", systemImage: "bookmark") { Task { await addBookmark(document) } }
                Button("编辑文本", systemImage: "pencil") { store.editDocument(document) }
                    .disabled(document.kind == .pdf)
                if document.kind == .pdf { Button("保存文本副本并编辑", systemImage: "doc.on.doc") { store.newText(body: document.text) } }
                Button(document.isFavorite ? "取消收藏" : "收藏", systemImage: "star") { Task { await toggleFavorite() } }
                Button("重命名", systemImage: "pencil.line") { renameText = document.title; showingRename = true }
                if let originalURL { ShareLink(item: originalURL, preview: SharePreview(document.title)) { Label("分享原文件", systemImage: "square.and.arrow.up") } }
                if let exportedTextURL { ShareLink(item: exportedTextURL, preview: SharePreview("\(document.title).txt")) { Label("分享 TXT 文本", systemImage: "text.alignleft") } }
                else {
                    Button(exportingText ? "正在准备 TXT…" : "准备 TXT 分享", systemImage: "text.alignleft") {
                        exportingText = true
                        Task {
                            do { exportedTextURL = try await store.repository.exportTextURL(for: document.id) }
                            catch { store.errorMessage = error.localizedDescription }
                            exportingText = false
                        }
                    }.disabled(exportingText)
                }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }.accessibilityLabel("更多操作")
        }
        .padding(.horizontal, 12).padding(.top, 4)
    }

    private func textContent(_ document: ReaderDocument) -> some View {
        // Derive page text and its offset from the same page value. Keeping
        // them in separate state lets a page switch briefly pair old text with
        // new paragraph IDs, which breaks initial search scrolling.
        let paragraphs = isPDF
            ? (document.pageTexts.indices.contains(pdfPage) ? PDFTextIndex.paragraphs(in: document.pageTexts[pdfPage]) : [])
            : textParagraphs
        return ReaderTextContent(document: document, paragraphs: paragraphs,
                          paragraphOffset: isPDF ? textIndex.paragraphRange(on: pdfPage).lowerBound : 0,
                          precomputedBlocks: isPDF ? nil : textBlocks,
                          query: query, textProgress: $textProgress,
                          currentParagraph: $currentParagraph, targetParagraph: $targetParagraph,
                          showingBookmarks: $showingBookmarks)
            .id(isPDF ? pdfPage : -1)
    }

    private func pdfContent(_ document: ReaderDocument) -> some View {
        VStack(spacing: 0) {
            if document.pageTexts.count > 0 {
                HStack {
                    Button { pdfPage = max(pdfPage - 1, 0); goToPDFPage(pdfPage) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("上一页")
                    TextField("页", value: Binding(get: { pdfPage + 1 }, set: { pdfPage = min(max($0 - 1, 0), document.pageTexts.count - 1); goToPDFPage(pdfPage) }), format: .number).keyboardType(.numberPad).multilineTextAlignment(.center).frame(width: 80).textFieldStyle(.roundedBorder)
                    Text("/ \(document.pageTexts.count)").foregroundStyle(AppTheme.secondaryText)
                    Button { pdfPage = min(pdfPage + 1, document.pageTexts.count - 1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("下一页").disabled(pdfPage + 1 >= document.pageTexts.count)
                    Spacer()
                    Menu("页面") { ForEach(document.pageTexts.indices, id: \.self) { page in Button("第 \(page + 1) 页") { pdfPage = page; goToPDFPage(page) } } }
                }.padding(.horizontal, 12)
                if mode == .text {
                    Text("第 \(pdfPage + 1) / \(document.pageTexts.count) 页").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    textContent(document)
                }
                else if pdfOpenFailed { ContentUnavailableView("无法打开 PDF", systemImage: "doc.questionmark", description: Text("原文件不存在或已损坏。请尝试重新导入。")) }
                else if let pdfDocument, pdfDocument.isLocked {
                    ContentUnavailableView { Label("PDF 已加密", systemImage: "lock.doc") } actions: { Button("输入密码") { showingPDFUnlock = true } }
                }
                else if let pdfDocument { PDFOriginalView(document: pdfDocument, pdfView: $pdfView, pageIndex: $pdfPage) { pdfPage = $0; textProgress = Double($0 + 1) / Double(max(document.pageTexts.count, 1)) } }
                else { ProgressView("打开 PDF…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else { ContentUnavailableView("PDF 原文不可用", systemImage: "doc.richtext") }
        }
    }

    private func findBar(_ document: ReaderDocument) -> some View {
        HStack {
            Image(systemName: "magnifyingglass")
            TextField("查找正文", text: $query).textInputAutocapitalization(.never).accessibilityIdentifier("reader.searchField")
            if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("清除查找") }
            if !query.isEmpty { Text(searching ? "查找中…" : (matchCount == 0 ? "无结果" : "\(matchCount) 个匹配")).font(.caption).foregroundStyle(AppTheme.secondaryText) }
        }.padding(10).background(AppTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 8)).padding(.horizontal, 20)
            .task(id: query) {
                searchSession.cancel()
                matchCount = 0
                pdfView?.clearSelection()
                searching = !query.isEmpty
                guard !query.isEmpty else { return }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                updatePDFMatches(query)
            }
    }

    private func updatePDFMatches(_ value: String) {
        guard !value.isEmpty else { matchCount = 0; pdfView?.clearSelection(); return }
        if isPDF, let pdfDocument {
            searchSession.search(value, in: pdfDocument) { count, first, finished in
                guard query == value else { return }
                matchCount = count
                searching = !finished
                if let first, let page = first.pages.first {
                    pdfPage = pdfDocument.index(for: page)
                    pdfView?.setCurrentSelection(first, animate: true)
                    pdfView?.go(to: page)
                }
            }
        } else if let text = document?.text {
            // Case-insensitive matches also support Latin text imported with Japanese content.
            var count = 0
            var searchRange = text.startIndex..<text.endIndex
            while let range = text.range(of: value, options: .caseInsensitive, range: searchRange) {
                count += 1
                searchRange = range.upperBound..<text.endIndex
            }
            matchCount = count
            searching = false
        }
    }

    private func locateReading(_ sentence: SpeechSegment) {
        currentParagraph = sentence.paragraphIndex
        if isPDF, let page = textIndex.page(forParagraph: sentence.paragraphIndex) {
            pdfPage = page
            mode = .original
            locateSpeechRequest += 1
        } else {
            targetParagraph = sentence.paragraphIndex
        }
    }

    private func goToPDFPage(_ index: Int) {
        guard mode == .original, let pdfDocument, index >= 0, pdfDocument.pageCount > index, let page = pdfDocument.page(at: index) else { return }
        pdfView?.go(to: page)
    }

    private func bookmarkSheet(_ document: ReaderDocument) -> some View {
        NavigationStack {
            List {
                if !outline.isEmpty {
                    Section("目录") {
                        ForEach(outline, id: \.id) { entry in
                            Button { if let page = entry.page { pdfPage = page; goToPDFPage(page); mode = .original; showingBookmarks = false } } label: {
                                Text(entry.title).padding(.leading, CGFloat(entry.level * 16)).frame(minHeight: 44, alignment: .leading)
                            }
                        }
                    }
                }
                if isPDF {
                    Section("页面") {
                        ForEach(document.pageTexts.indices, id: \.self) { page in
                            Button { pdfPage = page; mode = .original; showingBookmarks = false } label: {
                                HStack(spacing: 12) {
                                    if let thumbnails { PDFPageThumbnail(provider: thumbnails, page: page).frame(width: 52, height: 72) }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("第 \(page + 1) 页").font(.subheadline.weight(.semibold))
                                        Text(document.pageTexts[page].prefix(48)).font(.caption).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
                                    }
                                }.frame(minHeight: 76)
                            }
                        }
                    }
                }
                Section("书签") {
                    if document.bookmarks.isEmpty { Text("尚无书签").foregroundStyle(AppTheme.secondaryText) }
                    ForEach(document.bookmarks) { bookmark in
                        Button {
                            if bookmark.isOrphaned { return }
                            if let page = bookmark.pageIndex { pdfPage = page; goToPDFPage(page); mode = .original }
                            else { targetParagraph = bookmark.paragraphIndex }
                            showingBookmarks = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(bookmark.excerpt).lineLimit(2)
                                if bookmark.isOrphaned { Text("正文已修改 · 原位置失效，摘录已保留").font(.caption).foregroundStyle(AppTheme.secondaryText) }
                                Text("\(bookmark.pageIndex.map { "第 \($0 + 1) 页 · " } ?? "")\(bookmark.createdAt.formatted(date: .numeric, time: .omitted))").font(.caption).foregroundStyle(AppTheme.secondaryText)
                            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .swipeActions { Button("删除", role: .destructive) { Task { await removeBookmark(bookmark.id) } } }
                    }
                }
            }
            .navigationTitle("目录与书签")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { showingBookmarks = false }.frame(minWidth: 44, minHeight: 44) } }
        }
    }

    private struct OutlineEntry { let id: Int; let title: String; let page: Int?; let level: Int }
    private func outlineEntries(_ root: PDFOutline) -> [OutlineEntry] {
        var result: [OutlineEntry] = []
        func visit(_ node: PDFOutline, level: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                var pageIndex: Int?
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if let page = destination?.page { pageIndex = pdfDocument?.index(for: page) }
                result.append(OutlineEntry(id: result.count, title: child.label ?? "未命名", page: pageIndex, level: level))
                visit(child, level: level + 1)
            }
        }
        visit(root, level: 0)
        return result
    }

    private func loadDocument(_ document: ReaderDocument) async {
        hasLoaded = false
        exportedTextURL = nil
        textProgress = document.position.progress
        pdfPage = document.position.pageIndex
        currentParagraph = document.position.paragraphIndex
        let url = document.originalRelativePath == nil ? nil : try? await store.repository.originalURL(for: document.id)
        originalURL = url
        // The page index and the PDF file are independent, so prepare both at once.
        async let opening = Task.detached(priority: .userInitiated) { () -> PDFDocumentBox in
            PDFDocumentBox(document.kind == .pdf ? url.flatMap(PDFDocument.init(url:)) : nil)
        }.value
        if isPDF {
            textIndex = await Task.detached(priority: .userInitiated) { PDFTextIndex(pageTexts: document.pageTexts) }.value
            pdfPage = min(max(pdfPage, 0), max(document.pageTexts.count - 1, 0))
            currentParagraph = document.position.paragraphIndex
            alignParagraphWithPage()
        } else {
            let text = await Task.detached(priority: .userInitiated) { () -> ([String], [ReadingTextBlock]) in
                let paragraphs = document.paragraphs
                return (paragraphs, ReadingTextBlock.blocks(paragraphs: paragraphs, joinSoftLines: false))
            }.value
            textParagraphs = text.0; textBlocks = text.1
        }
        let box = await opening
        guard !Task.isCancelled else { return }
        if document.kind == .pdf, let url {
            thumbnails = PDFThumbnailProvider(url: url)
            pdfDocument = box.document
            pdfOpenFailed = box.document == nil
            if !query.isEmpty { updatePDFMatches(query) }
            if let pdfDocument, pdfDocument.isLocked { showingPDFUnlock = true }
            else { goToPDFPage(min(pdfPage, max((pdfDocument?.pageCount ?? 1) - 1, 0))) }
        } else if isPDF { pdfOpenFailed = true }
        guard !Task.isCancelled else { return }
        // Speech or a pending search can change the page while PDFKit opens.
        // Page-change persistence is suspended during loading, so reconcile the
        // current paragraph once more before making either reader mode visible.
        if isPDF {
            alignParagraphWithPage()
            if pdfPage != document.position.pageIndex {
                textProgress = Double(pdfPage + 1) / Double(max(document.pageTexts.count, 1))
            }
        }
        hasLoaded = true
    }

    private func alignParagraphWithPage() {
        let range = textIndex.paragraphRange(on: pdfPage)
        if !range.contains(currentParagraph) { currentParagraph = range.lowerBound }
    }

    private func savedParagraph() -> Int {
        if isPDF, store.playback.documentID == documentID,
           textIndex.page(forParagraph: store.playback.paragraphIndex) == pdfPage {
            return store.playback.paragraphIndex
        }
        return currentParagraph
    }

    private func savePosition(progress: Double? = nil, page: Int? = nil) {
        guard let document else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let position = ReadingPosition(paragraphIndex: savedParagraph(), pageIndex: page ?? pdfPage, progress: progress ?? textProgress)
            await store.perform { repository in try await repository.setPosition(id: document.id, position: position) }
        }
    }

    private func saveNow() {
        saveTask?.cancel()
        guard hasLoaded, document != nil else { return }
        let position = ReadingPosition(paragraphIndex: savedParagraph(), pageIndex: pdfPage, progress: textProgress)
        Task { @MainActor in
            await store.perform { repository in try await repository.setPosition(id: documentID, position: position) }
        }
    }
    @State private var targetParagraph: Int?
    private func addBookmark(_ document: ReaderDocument) async {
        let para = min(max(currentParagraph, 0), max((isPDF ? textIndex.paragraphCount : textParagraphs.count) - 1, 0))
        await store.perform { repository in try await repository.addBookmark(id: document.id, paragraphIndex: para, pageIndex: isPDF ? pdfPage : nil) }
    }
    private func toggleFavorite() async { await store.perform { repository in try await repository.toggleFavorite(id: documentID) } }
    private func renameDocument() async { await store.perform { repository in try await repository.rename(id: documentID, title: renameText) } }
    private func removeBookmark(_ id: UUID) async { await store.perform { repository in try await repository.removeBookmark(documentID: documentID, bookmarkID: id) } }
    private func unlockPDF() {
        guard let pdfDocument, pdfDocument.unlock(withPassword: pdfPassword) else { pdfUnlockError = "密码不正确，请重试。"; showingPDFUnlock = true; return }
        thumbnails?.unlock(with: pdfPassword)
        pdfPassword = ""; pdfUnlockError = nil; goToPDFPage(min(pdfPage, max(pdfDocument.pageCount - 1, 0)))
        if !query.isEmpty { updatePDFMatches(query) }
    }
}

private struct PDFDocumentBox: @unchecked Sendable {
    let document: PDFDocument?
    init(_ document: PDFDocument?) { self.document = document }
}

/// Thumbnails are drawn on a background queue from a separate PDFDocument,
/// so neither scrolling the page list nor the visible PDF waits for them.
final class PDFThumbnailProvider: @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "dev.aireader.pdf-thumbnails", qos: .utility)
    private let cache = NSCache<NSNumber, UIImage>()
    private let lock = NSLock()
    private var password: String?
    private var document: PDFDocument?

    init(url: URL) {
        self.url = url
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    /// Kept in memory only, for as long as the reader is open.
    func unlock(with password: String) { lock.lock(); self.password = password; lock.unlock() }

    func cached(_ page: Int) -> UIImage? { cache.object(forKey: page as NSNumber) }

    func thumbnail(page: Int) async -> UIImage? {
        if let image = cached(page) { return image }
        let request = Request()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: self.render(page, request)) }
            }
        } onCancel: { request.cancel() }
    }

    private func render(_ page: Int, _ request: Request) -> UIImage? {
        if let image = cached(page) { return image }
        // Rows that scrolled away should not delay the visible ones.
        guard !request.isCancelled else { return nil }
        if document == nil { document = PDFDocument(url: url) }
        lock.lock(); let password = self.password; lock.unlock()
        if let document, document.isLocked, let password { document.unlock(withPassword: password) }
        guard let document, !document.isLocked, let source = document.page(at: page) else { return nil }
        let image = autoreleasepool { source.thumbnail(of: CGSize(width: 104, height: 144), for: .mediaBox) }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        cache.setObject(image, forKey: page as NSNumber, cost: Int(pixels) * 4)
        return image
    }

    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }
}

private struct PDFPageThumbnail: View {
    let provider: PDFThumbnailProvider
    let page: Int
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image ?? provider.cached(page) { Image(uiImage: image).resizable().scaledToFit() }
            else { Color(.secondarySystemBackground) }
        }
        .task(id: page) { image = await provider.thumbnail(page: page) }
    }
}
