import Observation
import SwiftUI

/// The plans, kept on this iPhone. The watch gets a copy whenever they change.
@Observable
final class PlanStore {
    static let shared = PlanStore()

    private(set) var plans: [Plan]
    private static let key = "plans"

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Plan].self, from: $0) }
        plans = saved ?? []
    }

    /// The watch keeps no more than this.
    var hasRoom: Bool { plans.count < PlanCode.maxPlans }

    subscript(id: Plan.ID) -> Plan? { plans.first { $0.id == id } }

    /// Adds it, or puts it in the place of the one it was made from.
    func save(_ plan: Plan) {
        if let at = plans.firstIndex(where: { $0.id == plan.id }) {
            guard plans[at] != plan else { return }
            plans[at] = plan
        } else {
            plans.append(plan)
        }
        changed()
    }

    func delete(_ id: Plan.ID) {
        plans.removeAll { $0.id == id }
        changed()
    }

    private func changed() {
        #if DEBUG
        if Demo.isOn { return }
        #endif
        UserDefaults.standard.set(try? JSONEncoder().encode(plans), forKey: Self.key)
        WatchLink.shared.plansChanged()
    }

    #if DEBUG
    /// For screenshots in the simulator. Nothing is kept.
    func pretend(_ plans: [Plan]) { self.plans = plans }
    #endif
}

/// Where the plan screens are.
enum PlanPage: Hashable {
    case plan(Plan.ID)
}

private let planColor = Color.indigo

/// The plans on the Workouts tab, and whether the watch has them.
struct PlansCard: View {
    /// Makes a plan and opens it.
    let add: () -> Void
    /// Opens the sheet where the coach is asked for plans.
    let askCoach: () -> Void

    private var store = PlanStore.shared

    init(add: @escaping () -> Void, askCoach: @escaping () -> Void) {
        self.add = add
        self.askCoach = askCoach
    }

    var body: some View {
        Card {
            CardHeader(title: "Plans", symbol: "list.bullet.clipboard.fill", color: planColor) {
                if store.hasRoom {
                    Menu("New") {
                        Button("Write It Myself", systemImage: "square.and.pencil", action: add)
                        Button("Ask the Coach", systemImage: "sparkles", action: askCoach)
                    }
                    .font(.subheadline).buttonStyle(.borderless)
                }
            }
            if store.plans.isEmpty {
                Text("Write a workout down here, or have the Coach write one from your own lifts. The watch then leads you through it set by set: which exercise, how much weight, how many reps.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 10) {
                    ForEach(store.plans) { plan in
                        NavigationLink(value: PlanPage.plan(plan.id)) { PlanRow(plan: plan) }
                    }
                }
                PlanDelivery()
            }
        }
    }
}

private struct PlanRow: View {
    let plan: Plan

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(plan.summary).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// One line on where the plans are: on the watch, on their way, or held up by an old watch app.
struct PlanDelivery: View {
    private var store = PlanStore.shared
    private var link = WatchLink.shared

    var body: some View {
        if link.watchTakesPlans == false {
            Label("The watch needs a newer WristLink before it can take plans. They go over by themselves once it has one.", systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .font(.footnote)
        } else if !store.plans.contains(where: { !$0.items.isEmpty }) {
            Label("A plan goes to the watch once it has an exercise.", systemImage: "info.circle")
                .foregroundStyle(.secondary)
                .font(.footnote)
        } else if link.plansOnWatch == PlanCode.crc(store.plans) {
            Label("On the watch. Open Workout there and pick one.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.footnote)
        } else {
            Label("Goes to the watch the next time the two are connected.", systemImage: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
                .font(.footnote)
        }
    }
}

/// One plan: its name and its lines, which can be changed, moved and removed.
struct PlanView: View {
    let id: Plan.ID

    private var store = PlanStore.shared
    @State private var adding = false
    @State private var editing: Plan.Item?
    @State private var askDelete = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented

    init(id: Plan.ID) {
        self.id = id
        #if DEBUG
        if Demo.screen == "plan-item" { _editing = State(initialValue: PlanStore.shared[id]?.items.first) }
        if Demo.screen == "plan-exercise" { _adding = State(initialValue: true) }
        #endif
    }

    var body: some View {
        List {
            if let plan = store[id] {
                Section {
                    TextField("Name, such as Push day", text: Binding(
                        get: { store[id]?.name ?? "" },
                        set: { name in change { $0.name = String(name.prefix(30)) } }))
                }
                Section {
                    ForEach(plan.items) { item in
                        Button { editing = item } label: { ItemRow(item: item) }
                    }
                    .onDelete { at in change { $0.items.remove(atOffsets: at) } }
                    .onMove { from, to in change { $0.items.move(fromOffsets: from, toOffset: to) } }
                    if plan.items.count < PlanCode.maxItems {
                        Button { adding = true } label: { Label("Add Exercise", systemImage: "plus.circle.fill") }
                    }
                } header: {
                    Text("Exercises")
                } footer: {
                    Text("The watch goes through them from the top and shows the next set. If you start one from further down first, it stays with that until its sets are done, then goes back up. A set of something that isn't in the plan changes nothing.")
                }
                Section {
                    PlanDelivery()
                }
                Section {
                    Button("Delete Plan", role: .destructive) { askDelete = true }
                }
            }
        }
        .navigationTitle(store[id]?.title ?? "Plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(isPresented: $adding) {
            ExercisePicker { exercise in
                let last = Strength.lifts(ReadingStore.shared.workouts()).first { $0.exercise == exercise }?.last
                change { $0.items.append(Plan.Item(exercise: exercise, last: last)) }
            }
        }
        .sheet(item: $editing) { item in
            ItemEditor(item: item) { changed in
                change { plan in
                    if let at = plan.items.firstIndex(where: { $0.id == changed.id }) { plan.items[at] = changed }
                }
            }
        }
        .confirmationDialog("Delete this plan?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(id)
                dismiss()
            }
        } message: {
            Text("It goes from the watch too. The workouts you did with it stay.")
        }
        .onChange(of: isPresented) { _, shown in
            // Gone back from a new plan that was left as it came: not worth keeping
            if !shown, let plan = store[id], plan.items.isEmpty, plan.trimmedName.isEmpty { store.delete(id) }
        }
    }

    private func change(_ edit: (inout Plan) -> Void) {
        guard var plan = store[id] else { return }
        edit(&plan)
        store.save(plan)
    }
}

private struct ItemRow: View {
    let item: Plan.Item

    var body: some View {
        // The colours by name: inside a button, "primary" would mean the button's blue
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).foregroundStyle(Color.primary)
                Text(item.text).font(.footnote).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(.tertiaryLabel))
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The sets, reps and weight of one line. What is changed counts at once.
private struct ItemEditor: View {
    @State private var item: Plan.Item
    private let save: (Plan.Item) -> Void
    @Environment(\.dismiss) private var dismiss

    init(item: Plan.Item, save: @escaping (Plan.Item) -> Void) {
        _item = State(initialValue: item)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $item.sets, in: 1...PlanCode.maxSets) {
                        LabeledContent("Sets", value: "\(item.sets)")
                    }
                    Stepper(value: $item.reps, in: 1...PlanCode.maxReps) {
                        LabeledContent("Reps", value: "\(item.reps)")
                    }
                    Stepper(value: Binding(get: { item.kg ?? 0 }, set: { item.kg = $0 > 0 ? $0 : nil }), in: 0...PlanCode.maxKg, step: 2.5) {
                        LabeledContent("Weight", value: item.kg.map { "\(Strength.kilograms($0)) kg" } ?? "None")
                    }
                } footer: {
                    Text("With no weight, the watch starts from the one you last did this exercise with. It's where a set starts from: on the watch you note what you really did.")
                }
            }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: item) { _, now in save(now) }
        }
        .presentationDetents([.medium])
    }
}

/// The watch's exercises, grouped as its own picker groups them.
private struct ExercisePicker: View {
    let pick: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Exercise.groups, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.exercises, id: \.rawValue) { exercise in
                            Button(exercise.title) {
                                pick(exercise.rawValue)
                                dismiss()
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
