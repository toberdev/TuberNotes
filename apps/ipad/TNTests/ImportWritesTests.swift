import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
import TNModel

/// What an import writes to the disk, counted by the system. `TN_BENCH=1` runs
/// it, alone; the numbers are printed.
@Suite("GoodNotes: what an import writes", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil), .serialized)
@MainActor
struct ImportWritesTests {
    /// Bytes this process has written so far: into the system's cache, which is
    /// what an iPad's report of disk writes counts, and on to the disk.
    private static func written() -> (logical: UInt64, disk: UInt64) {
        var usage = [UInt64](repeating: 0, count: 64)
        // RUSAGE_INFO_V4: a 16-byte identity, then 8-byte counts.
        let result = usage.withUnsafeMutableBytes { usageOfProcess(getpid(), 4, $0.baseAddress!) }
        #expect(result == 0)
        return (usage[2 + 27], usage[2 + 17])
    }

    /// A page of writing: `strokes` of a couple of dozen curves each, as wide
    /// as a word's letters are.
    private static func page(_ number: Int, strokes: Int) -> GoodNotesFixture.Page {
        GoodNotesFixture.Page(order: String(format: "%06d", number), elements: (0..<strokes).map { at in
            let x = 60 + Double(at % 40) * 25, y = 80 + Double(at / 40) * 60
            let curves = (0..<24).map { step -> (control: (Double, Double), end: (Double, Double)) in
                let on = Double(step), wave = sin(Double(at * 7 + step)) * 12
                return ((x + on * 0.8, y + wave), (x + on * 0.8 + 0.4, y + wave / 2))
            }
            return GoodNotesFixture.stroke(from: (x, y), curves, depth: UInt64(at + 1))
        })
    }

    @Test("Writing by the thousand strokes, and by the thousand pages, into a library that has as much already", arguments: [(100, 500, 6), (1000, 10, 3)])
    func imports(pages: Int, strokes: Int, notebooks: Int) async throws {
        let scratch = try Scratch("import-writes"), library = Library(store: try LibraryStore(base: scratch.root))
        let data = GoodNotesFixture(pages: (0..<pages).map { Self.page($0, strokes: strokes) }).data
        for notebook in 1...notebooks {
            let before = Self.written(), clock = ContinuousClock.now
            #expect(try await library.importGoodNotes(data, named: "Notes \(notebook)", in: "") { _, _ in } != nil)
            let after = Self.written(), all = Double(after.logical - before.logical), count = Double(pages * strokes)
            print("TN_BENCH \(pages) pages of \(strokes), import \(notebook): \(Int(all / 1e6)) MB written, \(Int((Double(after.disk - before.disk)) / 1e6)) MB to the disk, "
                + "\(Int(all / count)) bytes a stroke, \(clock.duration(to: .now)), file \(data.count / 1_000_000) MB")
        }
        let space = try FileManager.default.subpathsOfDirectory(atPath: scratch.root.path).reduce(0) { sum, path in
            sum + ((try? FileManager.default.attributesOfItem(atPath: scratch.root.appending(path: path).path)[.size] as? Int) ?? 0)
        }
        print("TN_BENCH library: \(space / 1_000_000) MB on the disk")
    }
}

/// `libproc.h` is in no iOS SDK, and the simulator's process is a Mac's.
@_silgen_name("proc_pid_rusage")
private func usageOfProcess(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32
