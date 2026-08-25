import AppKit
import CoreGraphics
import Foundation

enum WallnotesError: LocalizedError {
    case invalidUTF8
    case noScreens
    case bitmapCreationFailed
    case pngCreationFailed

    var errorDescription: String? {
        switch self {
        case .invalidUTF8:
            return "~/Desktop/notes.md is not valid UTF-8"
        case .noScreens:
            return "no displays found"
        case .bitmapCreationFailed:
            return "could not create the wallpaper image"
        case .pngCreationFailed:
            return "could not encode the wallpaper as PNG"
        }
    }
}

struct RenderJob {
    let width: Int
    let height: Int
    let outputURL: URL
}

struct ThreadSafeAttributedText: @unchecked Sendable {
    let value: NSAttributedString
}

final class RenderResults: @unchecked Sendable {
    private let lock = NSLock()
    private var clipped: [Bool]
    private var firstError: Error?

    init(count: Int) {
        clipped = [Bool](repeating: false, count: count)
    }

    func store(_ result: Result<Bool, Error>, at index: Int) {
        lock.lock()
        defer { lock.unlock() }

        switch result {
        case .success(let value): clipped[index] = value
        case .failure(let error):
            if firstError == nil { firstError = error }
        }
    }

    func values() throws -> [Bool] {
        if let firstError { throw firstError }
        return clipped
    }
}

func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
    return CGDirectDisplayID(number.uint32Value)
}

func pixelSize(for screen: NSScreen, displayID: CGDirectDisplayID?) -> (width: Int, height: Int) {
    if let id = displayID {
        return (CGDisplayPixelsWide(id), CGDisplayPixelsHigh(id))
    }

    let scale = screen.backingScaleFactor
    return (
        Int((screen.frame.width * scale).rounded()),
        Int((screen.frame.height * scale).rounded())
    )
}

func styledText(_ text: String) -> NSAttributedString {
    let fontSize: CGFloat = 14
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.lineSpacing = fontSize * 0.18
    paragraph.defaultTabInterval = fontSize * 4
    let paragraphStyle = paragraph.copy() as! NSParagraphStyle

    return NSAttributedString(
        string: text,
        attributes: [
            .font: NSFont(name: "InputMono-Regular", size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.92, alpha: 1),
            .paragraphStyle: paragraphStyle,
        ]
    )
}

func renderWallpaper(text: NSAttributedString, job: RenderJob) throws -> Bool {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: job.width,
        pixelsHigh: job.height,
        bitsPerSample: 8,
        samplesPerPixel: 1,
        hasAlpha: false,
        isPlanar: false,
        colorSpaceName: .deviceWhite,
        bytesPerRow: 0,
        bitsPerPixel: 8
    ), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw WallnotesError.bitmapCreationFailed
    }

    bitmap.size = NSSize(width: job.width, height: job.height)

    let margin = max(64, CGFloat(min(job.width, job.height)) * 0.065)
    let textRect = NSRect(
        x: margin,
        y: margin,
        width: CGFloat(job.width) - (margin * 2),
        height: CGFloat(job.height) - (margin * 2)
    )

    let measuredHeight = text.boundingRect(
        with: NSSize(width: textRect.width, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: job.width, height: job.height).fill()
    text.draw(
        with: textRect,
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        context: nil
    )
    graphics.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw WallnotesError.pngCreationFailed
    }
    try png.write(to: job.outputURL, options: .atomic)

    return measuredHeight > textRect.height
}

func renderWallpapers(_ jobs: [RenderJob], text: NSAttributedString) throws -> [Bool] {
    if jobs.count == 1 {
        return [try renderWallpaper(text: text, job: jobs[0])]
    }

    let sharedText = ThreadSafeAttributedText(value: text)
    let results = RenderResults(count: jobs.count)
    DispatchQueue.concurrentPerform(iterations: jobs.count) { index in
        let result = Result {
            try autoreleasepool {
                try renderWallpaper(text: sharedText.value, job: jobs[index])
            }
        }
        results.store(result, at: index)
    }

    return try results.values()
}

@MainActor
func run() throws {
    let fileManager = FileManager.default
    let home = fileManager.homeDirectoryForCurrentUser
    let notesURL = home.appendingPathComponent("Desktop/notes.md")
    let outputDirectory = home.appendingPathComponent("Library/Application Support/Wallnotes")

    let notesData = try Data(contentsOf: notesURL)
    guard let notes = String(data: notesData, encoding: .utf8) else {
        throw WallnotesError.invalidUTF8
    }

    try fileManager.createDirectory(
        at: outputDirectory,
        withIntermediateDirectories: true
    )

    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    let screens = NSScreen.screens
    guard !screens.isEmpty else { throw WallnotesError.noScreens }

    let variantURL = outputDirectory.appendingPathComponent(".variant")
    let previousVariant = (try? String(contentsOf: variantURL, encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let variant: String
    switch previousVariant {
    case "a": variant = "b"
    case "b": variant = "c"
    case "c": variant = "a"
    default: variant = "c"
    }

    var jobs: [RenderJob] = []
    jobs.reserveCapacity(screens.count)
    for (index, screen) in screens.enumerated() {
        let id = displayID(for: screen)
        let size = pixelSize(for: screen, displayID: id)
        let identifier = id.map(String.init) ?? String(index)
        let baseName = "wallnotes-\(identifier)"
        let outputURL = outputDirectory.appendingPathComponent("\(baseName)-\(variant).png")
        jobs.append(RenderJob(
            width: size.width,
            height: size.height,
            outputURL: outputURL
        ))
    }

    let clipped = try renderWallpapers(jobs, text: styledText(notes))
    let workspace = NSWorkspace.shared
    let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
        .allowClipping: false,
        .fillColor: NSColor.black,
    ]
    var clippedScreens: [String] = []
    for index in screens.indices {
        try workspace.setDesktopImageURL(jobs[index].outputURL, for: screens[index], options: options)
        if clipped[index] { clippedScreens.append(screens[index].localizedName) }
    }

    try variant.write(to: variantURL, atomically: true, encoding: .utf8)

    print("Wallpaper updated from ~/Desktop/notes.md on \(screens.count) display(s).")
    if !clippedScreens.isEmpty {
        print("Warning: notes are too long to fit completely on: \(clippedScreens.joined(separator: ", "))")
    }
}

do {
    try MainActor.assumeIsolated {
        try run()
    }
} catch {
    fputs("wallnotes: \(error.localizedDescription)\n", stderr)
    exit(1)
}
