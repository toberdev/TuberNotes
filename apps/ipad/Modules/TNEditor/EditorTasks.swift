import CoreGraphics
import TNFormat
import TNModel
import TNNotebook

/// Tasks on the pages (`Docs/Contract.md`, *A task is writing with a circle
/// beside it*).
extension EditorViewModel {
    /// The calendar put up at a selection's toolbar for the tasks in it.
    package struct TaskDating: Identifiable {
        package let id: UInt64
        /// The button's place on the canvas.
        package let frame: CGRect
        package fileprivate(set) var day: TaskDay?
        let choose: @MainActor (TaskDay?) -> Void
    }

    func taskDayRequested(_ held: TaskDay?, at frame: CGRect, choose: @escaping @MainActor (TaskDay?) -> Void) {
        taskDating = TaskDating(id: (taskDating?.id ?? 0) + 1, frame: frame, day: held, choose: choose)
    }

    /// The tasks are due on `day`, in one step of the history.
    package func dateTasks(_ day: TaskDay?) {
        guard let dating = taskDating, dating.day != day else { return }
        taskDating?.day = day
        dating.choose(day)
    }

    package func dismissTaskDating() { taskDating = nil }

    #if DEBUG
    /// The first task on the page lassoed, for a picture, and its calendar up.
    package func poseTask(datesIt: Bool) { binding.surface.poseTask(datesIt: datesIt) }
    #endif

    /// Every task on the notebook's pages: `saved`, but for the pages held
    /// here, which are as the person left them.
    package func listedTasks(saved: [PageID: [ListedTask]]) -> [PageID: [ListedTask]] {
        let pages = Set(notebook.pageIDs)
        return saved.filter { pages.contains($0.key) }.merging(notebook.heldTasks) { $1 }.filter { !$0.value.isEmpty }
    }

    /// Ticks a task from the list of them all, or takes the tick back.
    package func tick(_ task: ListedTask, _ isDone: Bool) async -> Bool {
        guard !isReading, !binding.surface.isStrokeInFlight else { return false }
        commitTextEditing()
        let ticked = await notebook.tick(task.id, isDone, on: task.page)
        binding.drain()
        return ticked
    }
}
