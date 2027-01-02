import SwiftUI

/// Ask Claude about the readings, with the user's own Claude API key.
struct CoachView: View {
    private var session = CoachSession.shared
    @State private var key = ""
    @State private var question = ""
    @State private var askRemove = false
    @State private var planning = false
    @FocusState private var typing: Bool
    @AppStorage("goalSteps") private var goalSteps = 8000.0
    @AppStorage("goalDistance") private var goalDistance = 5.0
    @AppStorage("goalSleep") private var goalSleep = 8.0

    private static let questions = ["What should I train today?", "How is my week going?", "How can I recover better?"]

    init() {
        #if DEBUG
        if Demo.screen == "coach-answer" { CoachSession.shared.pretend() }
        if Demo.screen == "coach-plan" || Demo.screen == "coach-plans" { _planning = State(initialValue: true) }
        #endif
    }

    var body: some View {
        NavigationStack {
            List {
                if session.hasKey { asking } else { setup }
            }
            .navigationTitle("Coach")
            .onAppear { session.open() }
            .sheet(isPresented: $planning) { CoachPlanSheet() }
            .confirmationDialog("Remove the key?", isPresented: $askRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { session.removeKey() }
            } message: {
                Text("It's deleted from this iPhone, with the last answer. The key itself stays valid until you delete it at platform.claude.com.")
            }
        }
    }

    private var goals: Coach.Goals { Coach.Goals(steps: goalSteps, kilometres: goalDistance, sleepHours: goalSleep) }

    /// Sends the question with the readings as they are at this moment.
    private func ask(_ text: String) {
        typing = false
        let sent = Coach.summary(store: .shared, goals: goals, plans: PlanStore.shared.plans)
        Task { @MainActor in
            await session.ask(text, summary: sent)
            if session.problem == nil { question = "" }
        }
    }

    // MARK: Without a key

    @ViewBuilder private var setup: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 44)).foregroundStyle(.tint).accessibilityHidden(true)
                Text("Ask Claude About Your Readings").font(.title3.bold()).multilineTextAlignment(.center)
                Text("What to train today, how the week went, how to recover better. It answers from your own numbers.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .listRowBackground(Color.clear)

        Section {
            SecureField("Claude API key", text: $key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                Task {
                    await session.use(key: key)
                    if session.hasKey { key = "" }
                }
            } label: {
                if session.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Checking the Key")
                    }
                } else {
                    Text("Save Key")
                }
            }
            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.busy)
        } header: {
            Text("Your key")
        } footer: {
            Text("The coach runs on your own Claude API account. Make a key at platform.claude.com, under API keys, and paste it here. It's kept in this iPhone's Keychain and is sent to Anthropic only. A Claude app subscription is something else and has no key.")
        }

        problemSection

        Section("What it sends") {
            Text("Nothing until you ask. Each question then goes to Anthropic with a summary of your readings: today's recovery, the last seven days, your workouts, your best sets and your workout plans. Anthropic bills your API account for it, usually a few cents a question.")
            Text("Checking a new key sends no readings.")
        }
        .font(.subheadline)
    }

    // MARK: With a key

    @ViewBuilder private var asking: some View {
        Section {
            ForEach(Self.questions, id: \.self) { text in
                Button(text) { ask(text) }
            }
            HStack(spacing: 10) {
                TextField("Ask something else", text: $question)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit { ask(question) }
                Button { ask(question) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .buttonStyle(.borderless)
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask")
            }
        } header: {
            Text("Ask")
        } footer: {
            Text("Each question sends a summary of your readings to Anthropic and is billed to your API account.")
        }
        .disabled(session.busy)

        if session.busy {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Claude is reading your numbers").foregroundStyle(.secondary)
                }
            }
        }

        Section {
            Button { planning = true } label: {
                Label("Write Me Workout Plans", systemImage: "list.bullet.clipboard")
            }
        } footer: {
            Text("One for each day you train, from your own lifts. You look them over first, and the watch then leads you through them.")
        }
        .disabled(session.busy)

        problemSection

        if let said = session.said {
            Section {
                Text(said.answer.text).textSelection(.enabled)
                if said.answer.cutShort {
                    Text("It ran out of room here.").font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(said.question).textCase(nil)
            } footer: {
                Text("\(said.model), \(said.at.formatted(.relative(presentation: .named))). \(said.answer.inputTokens.formatted()) tokens in, \(said.answer.outputTokens.formatted()) out. A suggestion from your readings, not medical advice.")
            }
        }

        Section {
            if session.models.count > 1 {
                Picker("Model", selection: Binding(get: { session.model?.id ?? "" }, set: { session.choose(model: $0) })) {
                    ForEach(session.models) { Text($0.name).tag($0.id) }
                }
            }
            NavigationLink("See What's Sent") { SentView(goals: goals) }
            Button("Remove Key", role: .destructive) { askRemove = true }
        } footer: {
            Text("A bigger model thinks harder and costs more for each question.")
        }
    }

    @ViewBuilder private var problemSection: some View {
        if let problem = session.problem {
            Section {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }
}

/// The exact text that goes to Anthropic with a question.
private struct SentView: View {
    let goals: Coach.Goals

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("This goes to Anthropic with your question, and nothing else from this iPhone does.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(Coach.summary(store: .shared, goals: goals, plans: PlanStore.shared.plans)).font(.footnote.monospaced()).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("What's Sent")
        .navigationBarTitleDisplayMode(.inline)
    }
}
