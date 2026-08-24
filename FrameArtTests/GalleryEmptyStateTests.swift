import Testing
@testable import FrameArtKit
import FrameArtCore

/// Unit coverage for the gallery states that drive release-safe empty-state copy.
@Suite("Gallery Empty State")
struct GalleryEmptyStateTests {

    @Test("Hiding every artwork empties the gallery queue")
    @MainActor
    func hidingEveryArtworkClearsCurrentArtwork() {
        let state = FrameArtState()
        state.centerZoomEnabled = false
        state.disabledArtworkIDs = []
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 4)

        viewModel.applyCatalog(artworks, appState: state)
        state.disabledArtworkIDs = Set(artworks.map(\.id))
        viewModel.refilterQueue(appState: state)

        #expect(viewModel.catalogLoaded)
        #expect(state.displayQueue.isEmpty)
        #expect(state.currentArtwork == nil)
    }

    @Test("Not loaded and everything hidden are distinguishable")
    @MainActor
    func notLoadedDiffersFromEverythingHidden() {
        let unloadedState = FrameArtState()
        unloadedState.centerZoomEnabled = false
        unloadedState.disabledArtworkIDs = []
        let unloadedViewModel = GalleryViewModel()

        #expect(!unloadedViewModel.catalogLoaded)
        #expect(unloadedState.displayQueue.isEmpty)
        #expect(unloadedState.currentArtwork == nil)

        let hiddenState = FrameArtState()
        hiddenState.centerZoomEnabled = false
        hiddenState.disabledArtworkIDs = []
        let hiddenViewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 3)

        hiddenViewModel.applyCatalog(artworks, appState: hiddenState)
        hiddenState.disabledArtworkIDs = Set(artworks.map(\.id))
        hiddenViewModel.refilterQueue(appState: hiddenState)

        #expect(hiddenViewModel.catalogLoaded)
        #expect(hiddenState.displayQueue.isEmpty)
        #expect(hiddenState.currentArtwork == nil)
    }

    @Test("Resetting hidden artwork restores the gallery queue")
    @MainActor
    func resetAllRestoresQueue() {
        let state = FrameArtState()
        state.centerZoomEnabled = false
        state.disabledArtworkIDs = []
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 5)

        viewModel.applyCatalog(artworks, appState: state)
        state.disabledArtworkIDs = Set(artworks.map(\.id))
        viewModel.refilterQueue(appState: state)
        #expect(state.displayQueue.isEmpty)
        #expect(state.currentArtwork == nil)

        state.resetAllDisabledArtworks()
        viewModel.refilterQueue(appState: state)

        #expect(state.disabledArtworkIDs.isEmpty)
        #expect(Set(state.displayQueue.map(\.id)) == Set(artworks.map(\.id)))
        #expect(state.currentArtwork != nil)
    }
}
