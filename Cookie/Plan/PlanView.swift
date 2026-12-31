import SwiftUI

struct PlanView: View {
    @Bindable var planStore: PlanStore
    let todayStore: TodayStore

    @State private var showNewTaskSheet = false
    @State private var showNewProjectSheet = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Plan view", selection: $planStore.selectedSegment) {
                    ForEach(PlanSegment.allCases) { segment in
                        Text(segment.title).tag(segment)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("plan-segment-picker")

                content
            }
            .background(CookieColor.page.ignoresSafeArea())
            .navigationTitle("Plan")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showNewTaskSheet = true
                        } label: {
                            Label("New task", systemImage: "checkmark.circle")
                        }
                        .accessibilityIdentifier("plan-add-task-option")

                        Button {
                            showNewProjectSheet = true
                        } label: {
                            Label("New project", systemImage: "folder.badge.plus")
                        }
                        .accessibilityIdentifier("plan-add-project-option")
                    } label: {
                        Image(systemName: "plus")
                            .accessibilityLabel("Add task or project")
                    }
                    .accessibilityIdentifier("plan-add-menu")
                }
            }
            .sheet(isPresented: $showNewTaskSheet) {
                NewTaskSheet(planStore: planStore) {
                    Task { await todayStore.refresh() }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showNewProjectSheet) {
                NewProjectSheet(planStore: planStore)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .alert(
                "Couldn’t finish that",
                isPresented: Binding(
                    get: { planStore.actionError != nil },
                    set: { if !$0 { planStore.actionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { planStore.actionError = nil }
            } message: {
                if let error = planStore.actionError {
                    Text(error)
                }
            }
            .task {
                await planStore.loadIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch planStore.phase {
        case .idle, .loading:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Loading your plan…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("plan-loading-state")

        case .offline:
            ScrollView {
                ContentUnavailableView {
                    Label("You’re offline", systemImage: "wifi.slash")
                } description: {
                    Text("Reconnect to view your week and projects.")
                } actions: {
                    Button("Try again") {
                        Task { await planStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 48)
            }
            .refreshable { await planStore.refresh() }
            .accessibilityIdentifier("plan-offline-state")

        case .failed(let message):
            ScrollView {
                ContentUnavailableView {
                    Label("Couldn’t load Plan", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try again") {
                        Task { await planStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 48)
            }
            .refreshable { await planStore.refresh() }
            .accessibilityIdentifier("plan-error-state")

        case .loaded:
            switch planStore.selectedSegment {
            case .week:
                weekContent
            case .projects:
                projectsContent
            }
        }
    }

    private var weekContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                dayStrip

                if planStore.weekDaySections.isEmpty && planStore.tasksWithoutTime.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing planned this week", systemImage: "calendar")
                    } description: {
                        Text("Events and scheduled tasks for this week will show up here.")
                    }
                    .padding(.top, 32)
                } else {
                    ForEach(planStore.weekDaySections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.heading)
                                .font(.title3.bold())
                                .foregroundStyle(CookieColor.forest)

                            VStack(spacing: 10) {
                                ForEach(section.entries) { entry in
                                    weekEntryCard(entry)
                                }
                            }
                        }
                    }

                    if !planStore.tasksWithoutTime.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Without a time")
                                .font(.title3.bold())
                                .foregroundStyle(CookieColor.forest)

                            VStack(spacing: 10) {
                                ForEach(planStore.tasksWithoutTime) { task in
                                    unscheduledTaskCard(task)
                                }
                            }
                        }
                        .accessibilityIdentifier("plan-without-time-section")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .refreshable { await planStore.refresh() }
        .animation(reduceMotion ? nil : .default, value: planStore.weekDaySections.count)
        .accessibilityIdentifier("plan-week-scroll")
    }

    private var dayStrip: some View {
        HStack(spacing: 0) {
            ForEach(planStore.weekDays) { day in
                let isSelected = day.id == planStore.selectedDayISO
                Button {
                    planStore.selectedDayISO = day.id
                } label: {
                    VStack(spacing: 6) {
                        Text(day.weekdayLetter)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CookieColor.secondaryText)

                        Text(day.dayNumber)
                            .font(.body.weight(isSelected ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(isSelected ? .white : CookieColor.forest)
                            .frame(width: 38, height: 38)
                            .background(
                                isSelected ? CookieColor.heroCard : Color.clear,
                                in: Circle()
                            )
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(day.date.formatted(.dateTime.weekday(.wide).day().month()))\(isSelected ? ", selected" : "")")
            }
        }
        .accessibilityIdentifier("plan-day-strip")
    }

    private func weekEntryCard(_ entry: PlanWeekEntry) -> some View {
        let barColor: Color = switch entry.kind {
        case .event: CookieColor.forest
        case .scheduledTask: CookieColor.switchOn
        case .deadline: CookieColor.urgent
        }

        return HStack(spacing: 12) {
            Text(entry.timeLabel)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(CookieColor.secondaryText)
                .frame(minWidth: 52, alignment: .leading)

            RoundedRectangle(cornerRadius: 2)
                .fill(barColor)
                .frame(width: 3.5, height: 24)
                .accessibilityHidden(true)

            Text(entry.title)
                .font(.body.weight(.medium))
                .foregroundStyle(CookieColor.forest)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 52)
        .background(
            CookieColor.card,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.timeLabel), \(entry.title)")
    }

    private func unscheduledTaskCard(_ task: PlanTaskItem) -> some View {
        let due = CalendarDayFormat.dueLabel(for: task.dueDate)

        let findTimeButton = Button("Find a time") {
            Task {
                _ = await planStore.scheduleWithFoundTime(task)
                await todayStore.refresh()
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(CookieColor.forest)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(CookieColor.sage, in: Capsule())
        .buttonStyle(.plain)
        .accessibilityLabel("Find a time for \(task.content)")
        .accessibilityIdentifier("plan-find-time-\(task.id)")

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.content)
                            .font(.body.weight(.medium))
                            .foregroundStyle(CookieColor.forest)
                        if let due {
                            Text(due.text)
                                .font(.subheadline)
                                .foregroundStyle(due.isUrgent ? CookieColor.urgent : CookieColor.secondaryText)
                        }
                    }
                    findTimeButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.content)
                            .font(.body.weight(.medium))
                            .foregroundStyle(CookieColor.forest)
                            .fixedSize(horizontal: false, vertical: true)
                        if let due {
                            Text(due.text)
                                .font(.subheadline)
                                .foregroundStyle(due.isUrgent ? CookieColor.urgent : CookieColor.secondaryText)
                        }
                    }
                    Spacer(minLength: 8)
                    findTimeButton
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            CookieColor.card,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    private var projectsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if planStore.projectSections.isEmpty {
                    ContentUnavailableView {
                        Label("No projects yet", systemImage: "folder")
                    } description: {
                        Text("Create a project to group tasks and subtasks by area.")
                    } actions: {
                        Button("New project") {
                            showNewProjectSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CookieColor.forest)
                        .frame(minHeight: 44)
                    }
                    .padding(.top, 36)
                } else {
                    ForEach(planStore.projectSections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.title)
                                .font(.title3.bold())
                                .foregroundStyle(CookieColor.forest)

                            VStack(spacing: 0) {
                                ForEach(Array(section.projects.enumerated()), id: \.element.id) { index, node in
                                    if index > 0 {
                                        Divider()
                                            .overlay(CookieColor.hairline)
                                            .padding(.leading, 16)
                                    }
                                    projectCardSection(node)
                                }
                            }
                            .background(
                                CookieColor.card,
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .refreshable { await planStore.refresh() }
        .accessibilityIdentifier("plan-projects-scroll")
    }

    private func projectCardSection(_ node: ProjectNode) -> some View {
        let isExpanded = planStore.expandedProjectIDs.contains(node.id)
        return VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .default) {
                    if isExpanded {
                        planStore.expandedProjectIDs.remove(node.id)
                    } else {
                        planStore.expandedProjectIDs.insert(node.id)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.project.name)
                            .font(.headline)
                            .foregroundStyle(CookieColor.forest)
                        Text(node.progressLabel)
                            .font(.subheadline)
                            .foregroundStyle(CookieColor.secondaryText)
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CookieColor.secondaryText)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(node.project.name), \(node.progressLabel)")
            .accessibilityHint(isExpanded ? "Collapses project tasks." : "Expands project tasks.")
            .accessibilityIdentifier("project-row-\(node.id)")

            if isExpanded {
                ForEach(node.tasks) { task in
                    Divider()
                        .overlay(CookieColor.hairline)
                        .padding(.leading, 16)
                    projectTaskRow(task, subtasks: node.subtasksByParentID[task.id] ?? [])
                }
            }
        }
    }

    private func projectTaskRow(_ task: PlanTaskItem, subtasks: [PlanTaskItem]) -> some View {
        let due = CalendarDayFormat.dueLabel(for: task.dueDate)
        let isExpanded = planStore.expandedTaskIDs.contains(task.id)

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Button {
                    Task {
                        _ = await planStore.toggleTaskCompletion(task)
                        await todayStore.refresh()
                    }
                } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(CookieColor.switchOn)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(task.isCompleted ? "Mark \(task.content) incomplete" : "Mark \(task.content) done")
                .accessibilityIdentifier("project-task-toggle-\(task.id)")

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.content)
                        .font(.body)
                        .foregroundStyle(task.isCompleted ? CookieColor.secondaryText : CookieColor.forest)
                        .strikethrough(task.isCompleted)
                        .fixedSize(horizontal: false, vertical: true)

                    if let due, !task.isCompleted {
                        Text(due.text)
                            .font(.subheadline)
                            .foregroundStyle(due.isUrgent ? CookieColor.urgent : CookieColor.secondaryText)
                    }
                }
                .padding(.vertical, 10)

                Spacer()

                if !subtasks.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : .default) {
                            if isExpanded {
                                planStore.expandedTaskIDs.remove(task.id)
                            } else {
                                planStore.expandedTaskIDs.insert(task.id)
                            }
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CookieColor.forest)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Hide subtasks" : "Show \(subtasks.count) subtasks")
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 8)

            if isExpanded {
                ForEach(subtasks) { subtask in
                    Divider()
                        .overlay(CookieColor.hairline)
                        .padding(.leading, 40)

                    HStack(spacing: 8) {
                        Button {
                            Task { _ = await planStore.toggleTaskCompletion(subtask) }
                        } label: {
                            Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(CookieColor.switchOn)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(subtask.isCompleted ? "Mark \(subtask.content) incomplete" : "Mark \(subtask.content) done")

                        Text(subtask.content)
                            .font(.body)
                            .foregroundStyle(subtask.isCompleted ? CookieColor.secondaryText : CookieColor.forest)
                            .strikethrough(subtask.isCompleted)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer()
                    }
                    .padding(.leading, 28)
                    .padding(.trailing, 16)
                }
            }
        }
    }
}
