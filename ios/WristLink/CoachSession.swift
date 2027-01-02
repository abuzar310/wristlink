import Foundation
import Observation
import Security
import UIKit

/// The Claude API key, kept in this iPhone's Keychain and nowhere else: not in the app's files or
/// settings, and not in a backup that is restored to another device.
enum KeyStore {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.abuzar.wristlink.coach",
        kSecAttrAccount as String: "claude-api-key",
    ]

    static func read() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) -> Bool {
        SecItemDelete(item as CFDictionary)
        var new = item
        new[kSecValueData as String] = Data(key.utf8)
        new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    static func remove() {
        SecItemDelete(item as CFDictionary)
    }
}

/// A little more time from iOS for a request that is on its way when the app is left: about half a
/// minute, where it would otherwise be cut off at once. A request that is cut off may be billed all
/// the same, so the screens also say to keep the app open.
@MainActor
private final class Hold {
    private var task = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // The time is up. iOS calls this on the main thread and wants the task ended before it
            // returns, or it ends the app instead of putting it to sleep.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.end()
            }
        }
    }

    func end() {
        guard task != .invalid else { return }
        let ended = task
        task = .invalid
        UIApplication.shared.endBackgroundTask(ended)
    }
}

/// The coach as the screen sees it: whether there is a key, the models it can use, and the last answer.
/// Nothing goes to Anthropic except when a key is tried out (no readings with that) and when the user
/// asks. Opening the screen sends nothing.
@Observable
final class CoachSession {
    static let shared = CoachSession()

    struct Said: Equatable {
        let question: String
        let answer: Coach.Answer
        let model: String
        let at: Date
    }

    /// Plans Claude wrote, until they are kept or dropped. They aren't kept between launches.
    struct Offer: Equatable {
        let answer: Coach.PlanAnswer
        let model: String
    }

    private(set) var hasKey: Bool
    private(set) var models: [Coach.Model] = []
    private(set) var busy = false
    private(set) var problem: String?
    private(set) var said: Said?

    private(set) var writing = false
    private(set) var planProblem: String?
    private(set) var offer: Offer?

    /// The model the user picked, if any. Otherwise the newest of the opus line is asked.
    private(set) var chosenModel: String?

    var model: Coach.Model? { Coach.preferred(models, chosen: chosenModel) }

    /// Keeps nothing on disk: no cache and no cookies. The usual session may save a request, with the
    /// key in its header, in the app's cache file.
    private static let web = URLSession(configuration: .ephemeral)

    private enum Keys {
        static let model = "coachModel", question = "coachQuestion", answer = "coachAnswer", by = "coachAnswerBy"
        static let at = "coachAnswerAt", tokensIn = "coachTokensIn", tokensOut = "coachTokensOut", cut = "coachCutShort"
        static let models = "coachModels", listed = "coachModelsAt"
    }

    /// After this long the key's list of models is asked for again, with the next question.
    private static let listAge: TimeInterval = 24 * 3600

    private init() {
        hasKey = KeyStore.read() != nil
        let saved = UserDefaults.standard
        chosenModel = saved.string(forKey: Keys.model)
        // The list from last time, so that opening the screen sends nothing
        models = (saved.array(forKey: Keys.models) as? [[String: Any]] ?? []).compactMap { m -> Coach.Model? in
            guard let id = m["id"] as? String, let name = m["name"] as? String else { return nil }
            return Coach.Model(id: id, name: name, line: m["line"] as? String, maxTokens: m["maxTokens"] as? Int)
        }
        if let text = saved.string(forKey: Keys.answer), let at = saved.object(forKey: Keys.at) as? Date {
            said = Said(
                question: saved.string(forKey: Keys.question) ?? "",
                answer: Coach.Answer(text: text, cutShort: saved.bool(forKey: Keys.cut),
                                     inputTokens: saved.integer(forKey: Keys.tokensIn), outputTokens: saved.integer(forKey: Keys.tokensOut)),
                model: saved.string(forKey: Keys.by) ?? "Claude",
                at: at)
        }
    }

    @MainActor
    func choose(model id: String) {
        chosenModel = id
        UserDefaults.standard.set(id, forKey: Keys.model)
    }

    /// The screen is up. The Keychain can't be read while the iPhone is locked, which is how the app
    /// is sometimes started for the watch, so look again. Nothing is sent.
    @MainActor
    func open() {
        if !hasKey { hasKey = KeyStore.read() != nil }
    }

    /// The key's models, kept between launches.
    private func keep(_ found: [Coach.Model]) {
        models = found
        let list = found.map { m -> [String: Any] in
            var entry: [String: Any] = ["id": m.id, "name": m.name]
            if let line = m.line { entry["line"] = line }
            if let room = m.maxTokens { entry["maxTokens"] = room }
            return entry
        }
        UserDefaults.standard.set(list, forKey: Keys.models)
        UserDefaults.standard.set(Date.now, forKey: Keys.listed)
    }

    /// Tries a key out by asking which models it can use, which costs nothing, and keeps it if it works.
    @MainActor
    func use(key pasted: String) async {
        let key = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !busy else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let found = try await fetchModels(key: key)
            guard KeyStore.save(key) else {
                problem = "The key works, but this iPhone's Keychain didn't take it."
                return
            }
            keep(found)
            hasKey = true
        } catch {
            problem = Self.words(for: error)
        }
    }

    /// The key is gone from the Keychain, and the last answer with it.
    @MainActor
    func removeKey() {
        KeyStore.remove()
        hasKey = false
        models = []
        said = nil
        problem = nil
        offer = nil
        planProblem = nil
        for key in [Keys.question, Keys.answer, Keys.by, Keys.at, Keys.tokensIn, Keys.tokensOut, Keys.cut, Keys.models, Keys.listed] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Sends the question with the summary of the readings. Only ever called by a tap.
    @MainActor
    func ask(_ question: String, summary: String) async {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !busy, let key = KeyStore.read() else { return }
        busy = true
        problem = nil
        let hold = Hold("Asking the coach")
        defer {
            busy = false
            hold.end()
        }
        do {
            let model = try await currentModel(key: key)
            let (data, response) = try await Self.web.data(for: Coach.askRequest(key: key, model: model, summary: summary, question: question))
            let answer = try Coach.answer(from: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            let new = Said(question: question, answer: answer, model: model.name, at: .now)
            said = new
            let saved = UserDefaults.standard
            saved.set(new.question, forKey: Keys.question)
            saved.set(answer.text, forKey: Keys.answer)
            saved.set(new.model, forKey: Keys.by)
            saved.set(new.at, forKey: Keys.at)
            saved.set(answer.inputTokens, forKey: Keys.tokensIn)
            saved.set(answer.outputTokens, forKey: Keys.tokensOut)
            saved.set(answer.cutShort, forKey: Keys.cut)
        } catch {
            problem = Self.words(for: error)
        }
    }

    /// Asks for workout plans, with the summary of the readings and what they are to be for. Only
    /// ever called by a tap. What comes back waits in [offer] for the user to look over.
    @MainActor
    func writePlans(_ wish: Coach.PlanWish, most: Int, summary: String) async {
        guard !busy, !writing, let key = KeyStore.read() else { return }
        writing = true
        planProblem = nil
        let hold = Hold("Writing workout plans")
        defer {
            writing = false
            hold.end()
        }
        do {
            let model = try await currentModel(key: key)
            func fetch() async throws -> Coach.PlanAnswer {
                let (data, response) = try await Self.web.data(for: Coach.planRequest(key: key, model: model, summary: summary, wish: wish))
                return try Coach.plans(from: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, most: most)
            }
            let answer: Coach.PlanAnswer
            do {
                answer = try await fetch()
            } catch Coach.Failure.mismatch {
                // Anthropic's guide: an answer that missed its shape is thrown away, and asking again can work
                answer = try await fetch()
            }
            offer = Offer(answer: answer, model: model.name)
        } catch {
            planProblem = Self.words(for: error)
        }
    }

    /// The plans on offer were kept, or aren't wanted.
    @MainActor
    func dropOffer() {
        offer = nil
        planProblem = nil
    }

    /// The model to ask. Models come and go: the list is the key's own, and a day old at most.
    @MainActor
    private func currentModel(key: String) async throws -> Coach.Model {
        let listed = UserDefaults.standard.object(forKey: Keys.listed) as? Date
        if models.isEmpty || listed == nil || listed!.timeIntervalSinceNow < -Self.listAge {
            keep(try await fetchModels(key: key))
        }
        guard let model else { throw Coach.Failure.noModels }
        return model
    }

    private func fetchModels(key: String) async throws -> [Coach.Model] {
        let (data, response) = try await Self.web.data(for: Coach.modelsRequest(key: key))
        let found = try Coach.models(from: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        guard !found.isEmpty else { throw Coach.Failure.noModels }
        return found
    }

    private static func words(for error: Error) -> String {
        if let failure = error as? Coach.Failure { return failure.message }
        if error is URLError { return "Couldn't reach Anthropic. Check the internet connection and try again." }
        return error.localizedDescription
    }
}

#if DEBUG
extension CoachSession {
    /// For screenshots in the simulator, which has no key.
    func pretend() {
        hasKey = true
        models = [Coach.Model(id: "sample", name: "Claude (sample)", line: "opus", maxTokens: nil)]
        said = Said(
            question: "What should I train today?",
            answer: Coach.Answer(
                text: "Your recovery is 74% and your resting heart rate is a beat under your usual, so today can be a harder day: aim for an effort of 13 to 16.\n\nYou benched 65 kg for 8 yesterday, so leave the chest alone. Do legs and back instead: squats 4 sets of 8 at 75 kg, Romanian deadlifts 3 sets of 10, lat pulldowns 3 sets of 10 at 50 kg, then 15 minutes on the bike in zone 3 to reach the target.\n\nYou slept 6 h 40 min against a goal of 8, so get to bed earlier tonight.",
                cutShort: false, inputTokens: 1240, outputTokens: 610),
            model: "Claude (sample)", at: .now.addingTimeInterval(-300))
    }

    /// Plans as the coach might write them, for the same.
    func pretendPlans() {
        pretend()
        func line(_ exercise: Exercise, _ sets: Int, _ reps: Int, _ kg: Double? = nil) -> Plan.Item {
            Plan.Item(exercise: exercise.rawValue, sets: sets, reps: reps, kg: kg)
        }
        offer = Offer(
            answer: Coach.PlanAnswer(
                days: [
                    .init(plan: Plan(name: "Upper body", items: [line(.benchPress, 4, 8, 60), line(.barbellRow, 4, 8, 50), line(.shoulderPress, 3, 10, 30), line(.latPulldown, 3, 10, 47.5), line(.bicepsCurl, 3, 12, 12.5)]),
                          about: "Chest, back and shoulders, with the bench a little under your best."),
                    .init(plan: Plan(name: "Lower body", items: [line(.squat, 4, 8, 72.5), line(.romanianDeadlift, 3, 10, 60), line(.legPress, 3, 12), line(.calfRaise, 3, 15), line(.legRaise, 3, 12)]),
                          about: "Legs and core, starting from the squats you did last week."),
                ],
                note: "Do them on days that aren't next to each other, and rest a day after the lower body. When every set of a line comes easily two workouts running, add 2.5 kg to it.",
                inputTokens: 1890, outputTokens: 940),
            model: "Claude (sample)")
    }
}
#endif

extension Coach.Goals {
    /// The daily goals as they are set on the Today screen.
    static var saved: Coach.Goals {
        let saved = UserDefaults.standard
        func goal(_ key: String, _ usual: Double) -> Double { saved.object(forKey: key) as? Double ?? usual }
        return Coach.Goals(steps: goal("goalSteps", 8000), kilometres: goal("goalDistance", 5), sleepHours: goal("goalSleep", 8))
    }
}
