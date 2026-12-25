import Foundation
import TNModel
import TNNotebook

/// A notebook's planner pages (`Docs/Contract.md`, *A planner page knows its
/// date*): the dates new ones get, the way to today, and what this iPad shows
/// on them.
extension EditorViewModel {
    /// Whether the page being read is one.
    package var isOnPlanner: Bool { currentTemplate?.planner != nil }

    /// `template` with the date a page of it made at `place` has, or for nil the
    /// page being read once it is on it; as it is when it has none.
    package func dated(_ template: PageTemplate, at place: NewPagePlace?) -> PageTemplate {
        guard let span = template.planner?.span else { return template }
        let planner = switch place {
        case nil:
            if let own = currentTemplate?.planner {
                own.span == span ? own : notebook.planner(span, of: own.contains(PlannerDay(.now)) ? PlannerDay(.now) : own.days.lowerBound)
            } else {
                notebook.planner(span, beside: nil)
            }
        case .before: notebook.planner(span, beside: notebook.currentPageID, step: -1)
        case .after: notebook.planner(span, beside: notebook.currentPageID)
        case .last: notebook.planner(span, beside: notebook.pageIDs.last)
        }
        return template.with(planner: planner)
    }

    /// The page `day` is on, or nil when there is none.
    package func plannerPage(of day: PlannerDay) -> PageID? { notebook.page(of: day, like: notebook.currentPageID) }

    /// The page there would be for `day`, of the kind being read, for a
    /// notebook that has none and may be given one.
    package func missingPlanner(of day: PlannerDay) -> Planner? {
        guard !isReading, let own = currentTemplate?.planner, plannerPage(of: day) == nil else { return nil }
        return notebook.planner(own.span, of: day)
    }

    /// Puts a page of `planner` where its date belongs among the others of its
    /// kind, on the paper of the one being read, and goes to it.
    package func addPlannerPage(_ planner: Planner) async {
        guard let paper = currentTemplate, paper.planner != nil else { return }
        let others = notebook.pageIDs.compactMap { page in notebook.paper(of: page)?.drawn?.planner.flatMap { $0.span == planner.span ? (page, $0.first) : nil } }
        let place: PagePlace = if let before = others.last(where: { $0.1 < planner.first }) {
            .after(before.0)
        } else if let after = others.first {
            .before(after.0)
        } else {
            .after(notebook.currentPageID)
        }
        await add(newPageGeometry, .drawn(paper.with(planner: planner)), at: place)
    }

    /// The dates of the planner pages near the one being read. The stretch it
    /// looks in moves ten pages at a time, so turning a page reads nothing.
    package var plannersNear: Set<Planner> {
        let pages = navigatorPages, at = currentPageIndex / 10 * 10
        guard !isWhiteboard else { return [] }
        return Set(pages[max(at - 10, 0)..<min(at + 20, pages.count)].compactMap { notebook.paper(of: $0.id)?.drawn?.planner })
    }

    /// Has the pages show what is on this iPad's calendars, and today.
    package func show(_ marks: PlannerMarks) async {
        await notebook.show(marks)
        // The drain sends the canvases what changed.
        binding.intention {}
    }

    /// The iPad writes hours or days another way now.
    package func drawPagesAgain() {
        Task {
            await notebook.drawAgain()
            binding.intention {}
        }
    }
}
