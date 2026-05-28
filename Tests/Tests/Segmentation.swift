import Foundation
import Testing
@testable import Cadova

struct SegmentationTests {
    // MARK: Segment count math

    @Test func `draft produces fewer segments than defaults for a large circle`() {
        let radius = 20.0
        let draft = Segmentation.draft.segmentCount(circleRadius: radius)
        let defaults = Segmentation.defaults.segmentCount(circleRadius: radius)
        #expect(draft < defaults)
    }

    @Test func `draft produces fewer segments than defaults for a small arc`() {
        let radius = 5.0
        let draft = Segmentation.draft.segmentCount(arcRadius: radius, angle: 90°)
        let defaults = Segmentation.defaults.segmentCount(arcRadius: radius, angle: 90°)
        #expect(draft < defaults)
    }

    @Test func `draft produces fewer segments than defaults for a curve by length`() {
        let length = 100.0
        let draft = Segmentation.draft.segmentCount(length: length)
        let defaults = Segmentation.defaults.segmentCount(length: length)
        #expect(draft < defaults)
    }

    // MARK: Environment modifier

    @Test func `withDraftSegmentation produces a distinct cache entry from withDefaultSegmentation`() async throws {
        let sphere = Sphere(diameter: 20)
        let context = EvaluationContext()

        _ = try await context.result(for: sphere.withDefaultSegmentation(), in: .defaultEnvironment)
        let countAfterDefault = await context.cache3D.count

        _ = try await context.result(for: sphere.withDraftSegmentation(), in: .defaultEnvironment)
        let countAfterDraft = await context.cache3D.count

        // The two segmentation strategies produce different nodes, so a second cache entry is added.
        #expect(countAfterDraft > countAfterDefault)
    }

    @Test func `fixed segmentation uses the requested count`() {
        // Fixed segmentation ignores geometry size.
        let seg = Segmentation.fixed(12)
        #expect(seg.segmentCount(circleRadius: 1) == 12)
        #expect(seg.segmentCount(circleRadius: 100) == 12)
    }

    @Test func `fixed segmentation enforces a minimum of 3`() {
        let seg = Segmentation.fixed(1)
        #expect(seg.segmentCount(circleRadius: 5) >= 3)
    }
}
