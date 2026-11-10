import SwiftUI
import PDFKit

struct PDFOriginalView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var pdfView: PDFView?
    @Binding var pageIndex: Int
    let pageChanged: (Int) -> Void
    func makeUIView(context: Context) -> RestoringPDFView {
        let view = RestoringPDFView()
        view.autoScales = true; view.displayMode = .singlePageContinuous; view.displayDirection = .vertical; view.document = document
        view.pendingPage = document.page(at: pageIndex)
        DispatchQueue.main.async { pdfView = view }
        context.coordinator.attach(view)
        return view
    }
    func updateUIView(_ view: RestoringPDFView, context: Context) {
        context.coordinator.pageChanged = pageChanged
        if view.document !== document { view.document = document; view.pendingPage = document.page(at: pageIndex) }
        if view.pendingPage != nil { view.pendingPage = document.page(at: pageIndex) }
        else if view.currentPage.map({ document.index(for: $0) }) != pageIndex, let page = document.page(at: pageIndex) { view.go(to: page) }
        if pdfView !== view { DispatchQueue.main.async { pdfView = view } }
    }
    static func dismantleUIView(_ view: RestoringPDFView, coordinator: Coordinator) {
        coordinator.detach()
        view.document = nil
    }
    func makeCoordinator() -> Coordinator { Coordinator(pageChanged: pageChanged) }
    /// PDFKit resets its current page while receiving its initial viewport.
    /// Restore only after that layout, and suppress the temporary page-zero event.
    final class RestoringPDFView: PDFView {
        var pendingPage: PDFPage?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0, let page = pendingPage else { return }
            pendingPage = nil
            go(to: page)
        }
    }

    final class Coordinator: NSObject {
        var pageChanged: (Int) -> Void
        init(pageChanged: @escaping (Int) -> Void) { self.pageChanged = pageChanged }
        private weak var view: PDFView?
        func attach(_ view: PDFView) { self.view = view; NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: Notification.Name.PDFViewPageChanged, object: view) }
        @objc private func changed(_ notification: Notification) {
            guard let view = notification.object as? RestoringPDFView,
                  view.pendingPage == nil, let page = view.currentPage else { return }
            let index = view.document?.index(for: page) ?? 0
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.view === view,
                      let current = view.currentPage, view.document?.index(for: current) == index else { return }
                self.pageChanged(index)
            }
        }
        func detach() { NotificationCenter.default.removeObserver(self); view = nil }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
}
