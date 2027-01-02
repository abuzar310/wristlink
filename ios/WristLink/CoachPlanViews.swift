import SwiftUI

/// Asking the coach for workout plans: what they are to be for, then what it wrote, to keep or not.
/// Nothing is sent until "Write My Plans" is tapped, and nothing is saved until the plans are kept.
struct CoachPlanSheet: View {
    private var session = CoachSession.shared
    private var store = PlanStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var wish = Coach.PlanWish()
    /// The plans on offer that aren't to be kept.
    @State private var left: Set<Plan.ID> = []
    @FocusState private var typing: Bool

    init() {
        #if DEBUG
        if Demo.screen == "coach-plan" { CoachSession.shared.pretend() }
        if Demo.screen == "coach-plans" { CoachSession.shared.pretendPlans() }
        #endif
    }

    /// How many more plans the watch keeps.
    private var room: Int { max(0, PlanCode.maxPlans - store.plans.count) }

    var body: some View {
        NavigationStack {
            Group {
                if let offer = session.offer {
                    offered(offer)
                } else if session.hasKey {
                    asking
                } else {
                    ContentUnavailableView {
                        Label("The Coach Needs a Key", systemImage: "key.fill")
                    } description: {
                        Text("Add your Claude API key on the Coach tab. Then it can write plans from your own numbers.")
                    }
                }
            }
            .navigationTitle(session.offer == nil ? "Plans From the Coach" : "The Coach's Plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        // A swipe would leave the request running with nobody to show its plans to
        .interactiveDismissDisabled(session.writing)
        .onAppear {
            session.open()
            wish.days = min(wish.days, max(1, min(Coach.PlanWish.mostDays, room)))
        }
    }

    // MARK: Asking

    private var asking: some View {
        Form {
            Section {
                Picker("Aim", selection: $wish.goal) {
                    ForEach(Coach.PlanWish.Goal.allCases) { Text($0.rawValue).tag($0) }
                }
                Stepper(value: $wish.days, in: 1...max(1, min(Coach.PlanWish.mostDays, room))) {
                    LabeledContent("Workouts a week", value: "\(wish.days)")
                }
                Stepper(value: $wish.minutes, in: 30...120, step: 15) {
                    LabeledContent("Time for each", value: "\(wish.minutes) min")
                }
                Picker("Where", selection: $wish.place) {
                    ForEach(Coach.PlanWish.Place.allCases) { Text($0.rawValue).tag($0) }
                }
            } footer: {
                Text("One plan is written for each workout of the week.")
            }
            .disabled(session.writing)

            Section("Anything to work around") {
                TextField("A sore shoulder, no squats, only dumbbells up to 20 kg", text: $wish.note, axis: .vertical)
                    .lineLimit(2...4)
                    .focused($typing)
                    .onChange(of: wish.note) { _, new in
                        if new.count > Coach.PlanWish.noteLength { wish.note = String(new.prefix(Coach.PlanWish.noteLength)) }
                    }
            }
            .disabled(session.writing)

            Section {
                Button(action: write) {
                    if session.writing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Claude Is Writing Your Plans")
                        }
                    } else {
                        Text("Write My Plans")
                    }
                }
                .disabled(session.writing || session.busy || room < 1)
                NavigationLink("See What's Sent") { PlanSentView(wish: wish) }
            } footer: {
                Text(room < 1
                     ? "The watch keeps \(PlanCode.maxPlans) plans, and you have that many. Delete one first."
                     : session.writing
                     ? "Keep WristLink open until the plans are here. It can take a minute or two, and leaving may end a request that is already billed."
                     : "This sends a summary of your readings and your plans to Anthropic, and is billed to your API account. It can take a minute or two: keep WristLink open while it writes.")
            }

            if let problem = session.planProblem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
    }

    private func write() {
        typing = false
        let asked = wish
        let sent = Coach.summary(store: .shared, goals: .saved, plans: store.plans)
        let most = min(asked.days, room)
        Task { @MainActor in
            left = []
            await session.writePlans(asked, most: most, summary: sent)
        }
    }

    // MARK: What it wrote

    private func offered(_ offer: CoachSession.Offer) -> some View {
        let keeping = offer.answer.days.filter { !left.contains($0.id) }
        return List {
            if !offer.answer.note.isEmpty {
                Section { Text(offer.answer.note) }
            }
            ForEach(offer.answer.days) { day in
                Section {
                    ForEach(day.plan.items) { item in
                        LabeledContent(item.title, value: item.text)
                    }
                    Toggle("Keep This Plan", isOn: Binding(
                        get: { !left.contains(day.id) },
                        set: { keep in
                            if keep { left.remove(day.id) } else { left.insert(day.id) }
                        }))
                } header: {
                    Text(day.plan.title).textCase(nil).font(.headline).foregroundStyle(.primary)
                } footer: {
                    if !day.about.isEmpty { Text(day.about) }
                }
            }
            Section {
                Button(keeping.count == 1 ? "Save 1 Plan" : "Save \(keeping.count) Plans") { save(keeping) }
                    .disabled(keeping.isEmpty || keeping.count > room)
                Button("Ask Again") {
                    left = []
                    session.dropOffer()
                }
                Button("Keep None", role: .destructive) {
                    session.dropOffer()
                    dismiss()
                }
            } footer: {
                Text((keeping.count > room ? "There's room for \(room) more on the watch. " : "")
                     + "\(offer.model). \(offer.answer.inputTokens.formatted()) tokens in, \(offer.answer.outputTokens.formatted()) out. A suggestion from your readings, not medical advice. Look the weights over before you lift them: every line can be changed once it's saved.")
            }
        }
    }

    private func save(_ days: [Coach.PlanAnswer.Day]) {
        for day in days { store.save(day.plan) }
        session.dropOffer()
        dismiss()
    }
}

/// The exact text that goes to Anthropic when plans are asked for.
private struct PlanSentView: View {
    let wish: Coach.PlanWish

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("This goes to Anthropic when you ask for plans, and nothing else from this iPhone does.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(Coach.planQuestion(wish: wish, summary: Coach.summary(store: .shared, goals: .saved, plans: PlanStore.shared.plans)))
                    .font(.footnote.monospaced()).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("What's Sent")
        .navigationBarTitleDisplayMode(.inline)
    }
}
