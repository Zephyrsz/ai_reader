import PDFKit

/// PDFKit's asynchronous search retains only a count and the first selection.
/// A new delegate per query prevents queued callbacks from updating a later query.
@MainActor
final class PDFSearchSession {
    private weak var document: PDFDocument?
    private var delegate: SearchDelegate?
    private var generation = UUID()

    func cancel() {
        generation = UUID()
        document?.delegate = nil
        document?.cancelFindString()
        delegate = nil
        document = nil
    }

    func search(_ query: String, in document: PDFDocument,
                update: @escaping (Int, PDFSelection?, Bool) -> Void) {
        cancel()
        guard !query.isEmpty, !document.isLocked else { update(0, nil, true); return }
        self.document = document
        let token = generation
        let delegate = SearchDelegate { [weak self] count, selection, finished in
            guard self?.generation == token else { return }
            update(count, selection, finished)
        }
        self.delegate = delegate
        document.delegate = delegate
        document.beginFindString(query, withOptions: .caseInsensitive)
    }

    private final class SearchDelegate: NSObject, PDFDocumentDelegate {
        private var count = 0
        private let update: (Int, PDFSelection?, Bool) -> Void
        init(update: @escaping (Int, PDFSelection?, Bool) -> Void) { self.update = update }
        func didMatchString(_ instance: PDFSelection) {
            count += 1
            // Update only first result and final count, not the screen for every match.
            if count == 1 { update(count, instance, false) }
        }
        func documentDidEndDocumentFind(_ notification: Notification) { update(count, nil, true) }
    }
}
