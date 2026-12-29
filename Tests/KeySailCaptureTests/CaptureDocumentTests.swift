import Foundation
import CoreGraphics
import ImageIO
import Testing
@testable import KeySailCapture

@MainActor
struct CaptureDocumentTests {
    private func fixture() throws -> CGImage {
        let c = try #require(CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8,
                           bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 120, height: 100))
        return try #require(c.makeImage())
    }

    @Test func historyAndInvalidMarks() throws {
        let doc = CaptureDocument(image: try fixture())
        doc.add(CaptureMark(tool: .redact, points: [.zero, .zero]))
        #expect(doc.marks.isEmpty)
        let arrow = CaptureMark(tool: .arrow, points: [.zero, CGPoint(x: 1, y: 1)])
        doc.add(arrow)
        let comment = CaptureMark(tool: .comment, points: [.zero], label: "Проверка")
        doc.add(comment)
        #expect(doc.comments == [comment])
        doc.undo()
        #expect(doc.marks == [arrow])
        doc.redo()
        #expect(doc.comments == [comment])
        doc.remove(comment.id)
        #expect(doc.comments.isEmpty)
        doc.undo()
        #expect(doc.comments == [comment])
    }

    @Test func pngAtNativeResolutionAndOpaqueRedaction() throws {
        let doc = CaptureDocument(image: try fixture())
        doc.add(CaptureMark(tool: .redact, points: [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.8)]))
        let data = try #require(doc.pngData())
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.width == 120 && decoded.height == 100)
        let c = try #require(CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8,
                           bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(decoded, in: CGRect(x: 0, y: 0, width: 120, height: 100))
        let pixels = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        let offset = 50*480 + 60*4
        #expect(pixels[offset] == 0 && pixels[offset+1] == 0 && pixels[offset+2] == 0 && pixels[offset+3] == 255)
        #expect(pixels[0] == 255)
    }

    @Test func numberedCommentExportsAdditionalColumn() throws {
        let doc = CaptureDocument(image: try fixture())
        doc.add(CaptureMark(tool: .comment, points: [CGPoint(x: 0.5, y: 0.5)], label: "Нумерованный комментарий"))
        let exported = try #require(doc.renderedImage())
        #expect(exported.width > doc.image.width)
        #expect(doc.renderedImage(includeComments: false)?.width == doc.image.width)
    }

    @Test func movingResizingDuplicatingAndLayers() throws {
        let doc = CaptureDocument(image: try fixture())
        let shape = CaptureMark(tool: .rectangle, points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.4, y: 0.4)])
        doc.add(shape)
        #expect(shape.hit(CGPoint(x: 12, y: 10), in: doc.pixelSize))
        #expect(!shape.hit(CGPoint(x: 29, y: 24), in: CGSize(width: 120, height: 100)))
        let moved = shape.translated(dx: 2, dy: -2)
        #expect(abs(moved.bounds.maxX-1) < 0.0001)
        #expect(abs(moved.bounds.minY) < 0.0001)
        doc.replace(moved)
        #expect(doc.marks.first?.id == shape.id)
        let resized = moved.resized(to: CGPoint(x: 0.93, y: 0.3), keepingProportions: false, imageSize: doc.pixelSize)
        doc.replace(resized)
        #expect(doc.marks.first?.points.last == CGPoint(x: 0.93, y: 0.3))
        let duplicate = try #require(doc.duplicate(shape.id))
        #expect(duplicate != shape.id)
        doc.moveLayer(duplicate, forward: false)
        #expect(doc.marks.first?.id == duplicate)
        doc.undo()
        #expect(doc.marks.last?.id == duplicate)
    }

    @Test func blurAndRedactionAreFlattenedAndRedactionWins() throws {
        let doc = CaptureDocument(image: try fixture())
        let first = CGPoint(x: 0.1, y: 0.1), last = CGPoint(x: 0.9, y: 0.9)
        doc.add(CaptureMark(tool: .redact, points: [first, last]))
        doc.add(CaptureMark(tool: .blur, points: [first, last]))
        #expect(doc.blurredImage() != nil)
        let flattened = try #require(doc.renderedImage(includeComments: false))
        let c = try #require(CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8,
                           bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(flattened, in: CGRect(x: 0, y: 0, width: 120, height: 100))
        let pixels = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        let offset = 50*480 + 60*4
        #expect(pixels[offset] == 0 && pixels[offset+1] == 0 && pixels[offset+2] == 0 && pixels[offset+3] == 255)
        #expect(flattened.width == 120)
    }

    @Test func recognitionCropsOnlySelectedPixelsAndIncludesRedactions() throws {
        // Four synthetic quadrants avoid any dependence on OCR accuracy or device locale.
        let c = try #require(CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8,
                           bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        c.fill(CGRect(x: 0, y: 50, width: 60, height: 50))
        c.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        c.fill(CGRect(x: 60, y: 50, width: 60, height: 50))
        c.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 60, height: 50))
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        c.fill(CGRect(x: 60, y: 0, width: 60, height: 50))
        let doc = CaptureDocument(image: try #require(c.makeImage()))
        let region = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
        let cropped = try #require(doc.recognitionImage(in: region))
        #expect(cropped.width == 24 && cropped.height == 20)
        func pixel(_ image: CGImage) throws -> [UInt8] {
            let buffer = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                               bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            buffer.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let p = try #require(buffer.data).assumingMemoryBound(to: UInt8.self)
            return Array(UnsafeBufferPointer(start: p, count: 4))
        }
        #expect(try pixel(cropped) == [255, 0, 0, 255])
        let bottomRight = try #require(doc.recognitionImage(in: CGRect(x: 0.6, y: 0.6, width: 0.2, height: 0.2)))
        #expect(try pixel(bottomRight) == [255, 255, 255, 255])
        doc.add(CaptureMark(tool: .redact, points: [CGPoint(x: 0.05, y: 0.05), CGPoint(x: 0.35, y: 0.35)]))
        let hidden = try #require(doc.recognitionImage(in: region))
        #expect(try pixel(hidden) == [0, 0, 0, 255])
        #expect(doc.recognitionImage(in: CGRect(x: 1.1, y: 1.1, width: 0.2, height: 0.2)) == nil)
        #expect(doc.recognitionImage(in: .zero) == nil)
        #expect(doc.recognitionImage()?.width == 120)
    }
}
