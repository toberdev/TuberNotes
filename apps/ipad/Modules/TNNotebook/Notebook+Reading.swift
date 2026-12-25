import TNCore
import TNFormat
import TNModel

/// A notebook open to read only (`Docs/Contract.md`, *A notebook open to read
/// is not changed*). This is the last of the places that keep it so: the
/// canvas and the editor have asked before anything gets here.
extension Notebook {
    /// Open to read only, or to write again, and kept for this device as it
    /// changes. No text box is open: what was typed is in custody first.
    package func setReading(_ isReading: Bool) {
        guard isReading != self.isReading else { return }
        TNPrecondition.require(!hasTextSession, "a notebook was opened to read with a text box open")
        self.isReading = isReading
        let store = store, before = readingWrite
        readingWrite = Task {
            await before?.value
            do { try await store.writeReading(isReading) } catch {
                TNLog.event(.notebook, "open to read \(isReading) was not kept: \(error)")
            }
        }
    }

    /// Answers a report the notebook does nothing for with its pages as they
    /// are.
    package func answer(_ report: ReportSeq) { emitStructure(answering: report) }

    static let openToRead = "the notebook is open to read only"

    /// Asked first, and again after every wait, by an edit that can say why
    /// it did not happen.
    func requireWriting() throws(FormatFault) {
        if isReading { throw .invalidWrite(Self.openToRead) }
    }

    /// Asked by an edit with no such answer to give: a request for one here is
    /// a door somebody left open.
    func requireWriting(_ what: String) {
        TNPrecondition.require(!isReading, "\(what) was asked of notebook \(notebookID), which is open to read only")
    }
}
