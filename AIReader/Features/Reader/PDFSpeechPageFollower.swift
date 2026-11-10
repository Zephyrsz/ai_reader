import SwiftUI
import ReaderCore

/// Listen here rather than in the screen: sentence/status changes do not
/// rebuild PDFKit. Only crossing a PDF page changes the reader's page binding.
@MainActor
struct PDFSpeechPageFollower: View {
    @Environment(AppStore.self) private var store
    let documentID: UUID
    let index: PDFTextIndex
    @Binding var page: Int

    var body: some View {
        Color.clear.frame(height: 0).accessibilityHidden(true)
            .onChange(of: store.playback.paragraphIndex) { _, paragraph in
                guard store.preferences.followSpeech, store.playback.documentID == documentID,
                      let next = index.page(forParagraph: paragraph), next != page else { return }
                page = next
            }
    }
}
