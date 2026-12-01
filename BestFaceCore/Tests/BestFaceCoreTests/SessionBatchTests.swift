#if !SWIFT_PACKAGE
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BestFace

/// Loading a second batch must not come up empty, and a third batch in the
/// same session must replace it. The picker's empty-clear notification is
/// allowed to never arrive.
@MainActor
final class SessionBatchTests: XCTestCase {
    func testBatchesAThenBThenCLoadInOneSession() throws {
        let session = SessionModel()
        let batches = [("A", 2), ("B", 3), ("C", 2)]
        for (name, count) in batches {
            if !session.drafts.isEmpty {
                session.testingArmProgrammaticClear()
                session.startOver()
                // The clear's onChange never arrives. The next real selection must still load.
                XCTAssertTrue(session.testingAcceptPickerChange(isEmpty: false), name)
            }
            let photos = try (1...count).map { index in
                (id: "\(name)-\(index)", data: try tinyJPEG(brightness: UInt8(40 * index)))
            }
            session.testingLoadBatch(photos)
            XCTAssertEqual(session.drafts.map(\.id), photos.map(\.id), name)
            XCTAssertFalse(session.isWorking, name)
            XCTAssertEqual(session.step, .pick, name)
            XCTAssertTrue(session.drafts.allSatisfy { !$0.thumbnailJPEG.isEmpty }, name)
        }
    }

    func testAnEmptyClearDoesNotBlockTheNextBatch() throws {
        let session = SessionModel()
        session.testingLoadBatch([
            ("A-1", try tinyJPEG(brightness: 30)),
            ("A-2", try tinyJPEG(brightness: 180))
        ])
        session.testingArmProgrammaticClear()
        session.startOver()
        XCTAssertFalse(session.testingAcceptPickerChange(isEmpty: true))
        XCTAssertTrue(session.drafts.isEmpty)
        XCTAssertFalse(session.isWorking)

        XCTAssertTrue(session.testingAcceptPickerChange(isEmpty: false))
        session.testingLoadBatch([
            ("B-1", try tinyJPEG(brightness: 60)),
            ("B-2", try tinyJPEG(brightness: 90))
        ])
        XCTAssertEqual(session.drafts.map(\.id), ["B-1", "B-2"])
        XCTAssertFalse(session.isWorking)
    }

    func testExportRound6CropsWhenAsked() throws {
        let asked = ProcessInfo.processInfo.environment["BESTFACE_EXPORT_CROPS"] == "1"
            || FileManager.default.fileExists(atPath: "/tmp/bestface-export-crops")
        guard asked else { return }
        let originals = URL(fileURLWithPath: "/Users/photojoseph/Developer/group-photo-fixer-screenshots/r3/originals")
        let output = URL(fileURLWithPath: "/Users/photojoseph/Developer/group-photo-fixer-screenshots/r6")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let batches: [(String, [String])] = [
            ("cave", ["IMG_6317.HEIC", "IMG_6318.HEIC"]),
            ("boys", ["IMG_6365.HEIC", "IMG_6366.HEIC"]),
            ("sunset", ["IMG_6069.HEIC", "IMG_6070.HEIC", "IMG_6071.HEIC", "IMG_6072.HEIC"])
        ]
        for (name, files) in batches {
            let datas = try files.map { try Data(contentsOf: originals.appendingPathComponent($0)) }
            if name == "cave", let image = ImageCoding.image(data: datas[0], maxPixel: 1600) {
                let read = FaceReading.read(image: image)
                let withEyes = read.filter { $0.landmarks.leftEye != nil }.count
                print("BestFace cave read \(read.count) withEyes \(withEyes) spacing \(read.map { $0.eyeSpacing.map { String(format: "%.2f", $0) } ?? "-" })")
            }
            let made = try PhotoPipeline.make(from: datas) { _ in }
            print("BestFace \(name) base \(made.baseShotIndex) choices \(made.choices)")
            for (index, person) in made.people.enumerated() {
                let parts = person.versions.map { version in
                    let eyes = Int((version.score.eyesOpen * 100).rounded())
                    let smile = Int((version.score.smile * 100).rounded())
                    let total = Int((version.score.total * 100).rounded())
                    return "s\(version.shotIndex) \(total) smile \(smile) eyes \(eyes) \(version.canUse ? "ok" : "POOR")"
                }
                print("BestFace \(name) face \(index + 1) id \(person.id) \(parts.joined(separator: " | "))")
            }
            if name == "sunset", let auto = ImageCoding.image(fromJPEG: made.resultJPEG) {
                try writePNG(auto, to: output.appendingPathComponent("sunset-auto.png"))
            }
            if name == "boys", let auto = ImageCoding.image(fromJPEG: made.resultJPEG) {
                try writePNG(auto, to: output.appendingPathComponent("boys-auto.png"))
            }
            guard let baseImage = ImageCoding.image(fromJPEG: made.plan.shotJPEGs[made.baseShotIndex]) else { continue }
            for (index, person) in made.people.enumerated() {
                let number = index + 1
                if let before = crop(baseImage, hotspot: person.hotspot) {
                    try writePNG(before, to: output.appendingPathComponent("\(name)-face\(number)-base-before.png"))
                }
                for version in person.versions where version.canUse && version.shotIndex != made.baseShotIndex {
                    var choices = made.automaticChoices
                    choices[person.id] = version.shotIndex
                    guard let rendered = FaceCompositor.render(plan: made.plan, choices: choices),
                          let image = ImageCoding.image(fromJPEG: rendered.jpeg),
                          let after = crop(image, hotspot: person.hotspot) else { continue }
                    try writePNG(after, to: output.appendingPathComponent("\(name)-face\(number)-shot\(version.shotIndex)-after.png"))
                }
            }
        }
    }

    private func crop(_ image: CGImage, hotspot: Rect2D) -> CGImage? {
        let pad = 0.55
        let rect = CGRect(
            x: (hotspot.x - hotspot.width * pad) * Double(image.width),
            y: (hotspot.y - hotspot.height * pad) * Double(image.height),
            width: hotspot.width * (1 + pad * 2) * Double(image.width),
            height: hotspot.height * (1 + pad * 2) * Double(image.height)
        ).integral
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let inside = rect.intersection(bounds)
        guard inside.width > 2, inside.height > 2 else { return nil }
        return image.cropping(to: inside)
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    func testPreviousArrowWrapsFromTheFirstFaceToTheLast() {
        let session = SessionModel()
        session.people = (0..<4).map { index in
            ReviewPerson(
                id: index,
                hotspot: Rect2D(x: 0.1 + Double(index) * 0.2, y: 0.3, width: 0.15, height: 0.2),
                versions: []
            )
        }
        session.selectedPersonID = session.people[0].id
        session.stepSelection(by: -1)
        XCTAssertEqual(session.selectedPersonID, session.people[3].id)
        XCTAssertEqual(session.displayNumber(for: session.people[3].id), 4)
    }

    func testTappingShotTwoSelectsItAsTheBase() {
        let session = SessionModel()
        session.shots = [
            ReviewShot(index: 0, thumbnailJPEG: Data([1])),
            ReviewShot(index: 1, thumbnailJPEG: Data([2]))
        ]
        session.baseShotIndex = 0
        session.useShotAsBase(1)
        XCTAssertEqual(session.baseShotIndex, 1)
        session.useShotAsBase(1)
        XCTAssertEqual(session.baseShotIndex, 1)
    }

    func testStartOverBackAndANewPickDropALatePrecache() throws {
        let session = SessionModel()
        session.testingLoadBatch([
            ("A-1", try tinyJPEG(brightness: 20)),
            ("A-2", try tinyJPEG(brightness: 200))
        ])
        let token = session.testingPrecacheToken
        session.testingDeliverPrecache(["0=1": Data([1, 2, 3])], token: token)
        XCTAssertEqual(session.testingCachedPreviewCount, 1)

        session.startOver()
        session.testingDeliverPrecache(["0=1": Data([9, 9, 9])], token: token)
        XCTAssertEqual(session.testingCachedPreviewCount, 0)
        XCTAssertTrue(session.drafts.isEmpty)
        XCTAssertFalse(session.isWorking)

        session.testingLoadBatch([
            ("B-1", try tinyJPEG(brightness: 70)),
            ("B-2", try tinyJPEG(brightness: 80))
        ])
        let duringB = session.testingPrecacheToken
        session.backToPicker()
        session.testingDeliverPrecache(["0=0": Data([4])], token: duringB)
        XCTAssertEqual(session.testingCachedPreviewCount, 0)

        let duringNext = session.testingPrecacheToken
        session.testingLoadBatch([
            ("C-1", try tinyJPEG(brightness: 10)),
            ("C-2", try tinyJPEG(brightness: 15))
        ])
        session.testingDeliverPrecache(["1=1": Data([5])], token: duringNext)
        XCTAssertEqual(session.testingCachedPreviewCount, 0)
        XCTAssertEqual(session.drafts.map(\.id), ["C-1", "C-2"])
    }

    private func tinyJPEG(brightness: UInt8) throws -> Data {
        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = brightness
            pixels[index + 1] = brightness
            pixels[index + 2] = brightness
            pixels[index + 3] = 255
        }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw XCTSkip("Could not draw a test photo")
        }
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw XCTSkip("Could not write a test photo")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw XCTSkip("Could not write a test photo")
        }
        return jpeg as Data
    }
}
#endif
