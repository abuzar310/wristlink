import Foundation

/// Asking Claude about the readings: what is sent, and what comes back. There is no key and no
/// network in this file, only the requests and the reading of the answers, so the checks can run it.
///
/// The requests follow Anthropic's API reference (List Models, Create a Message). No model is named
/// here: the app asks which ones the key can use and takes the newest of the "opus" line unless the
/// user picks another.
enum Coach {
    static let modelsURL = URL(string: "https://api.anthropic.com/v1/models?limit=1000")!
    static let messagesURL = URL(string: "https://api.anthropic.com/v1/messages")!
    /// The API version these requests are written for.
    static let version = "2026-10-21"

    /// Room for the answer. The thinking a model does first counts towards it too.
    static let maxTokens = 8000
    /// For a model that doesn't say how much it can write.
    static let safeTokens = 4096

    struct Model: Equatable, Identifiable {
        let id: String
        let name: String
        /// "opus", "sonnet" and so on, or nil for a model that belongs to no line.
        let line: String?
        /// The most it can write in one answer, if it says.
        let maxTokens: Int?
    }

    struct Answer: Equatable {
        let text: String
        /// It ran out of room before it was done.
        let cutShort: Bool
        let inputTokens, outputTokens: Int
    }

    enum Failure: Error, Equatable {
        /// The key wasn't accepted. With this and the next two come Anthropic's own words, if it gave any.
        case key(String?)
        case billing(String?)
        case notAllowed(String?)
        /// A spending limit set on the account has been reached.
        case spendLimit
        /// Too many requests, or Anthropic's servers are busy or down.
        case busy
        /// Claude declined to answer, perhaps saying why.
        case refused(String?)
        /// It answered with nothing to show.
        case empty
        /// No model the key can use.
        case noModels
        /// Anything else, in Anthropic's words if it gave any.
        case other(String)

        var message: String {
            switch self {
            case .key(let said):
                Self.with(said, "Anthropic didn't accept that key. It has to be a Claude API key from platform.claude.com, which starts with sk-ant. A Claude app subscription doesn't come with one.")
            case .billing(let said): Self.with(said, "There's a problem with the billing of this API account. Check it at platform.claude.com.")
            case .notAllowed(let said): Self.with(said, "This key isn't allowed to do that. Check its workspace and permissions at platform.claude.com.")
            case .spendLimit: "This API account has reached its spending limit. It works again when the limit is raised or the month is over."
            case .busy: "Anthropic's servers are busy or this key has sent too much for now. Try again in a minute."
            case .refused(let why): why.map { "Claude declined to answer that: \($0)" } ?? "Claude declined to answer that."
            case .empty: "Claude ran out of room before it wrote an answer. Try a shorter question."
            case .noModels: "This key can't use any model right now."
            case .other(let text): text
            }
        }

        /// Anthropic's words say which of several causes it was, so they're shown after ours.
        private static func with(_ said: String?, _ text: String) -> String {
            said.map { "\(text) Anthropic said: \($0)" } ?? text
        }
    }

    // MARK: Requests

    private static func signed(_ url: URL, key: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(version, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        return request
    }

    /// Which models the key can use. Also how a new key is tried out, since it costs nothing.
    static func modelsRequest(key: String) -> URLRequest {
        var request = signed(modelsURL, key: key)
        request.timeoutInterval = 30
        return request
    }

    /// One question with the summary of the readings. Thinking and effort are left at the model's own.
    static func askRequest(key: String, model: Model, summary: String, question: String) -> URLRequest {
        var request = signed(messagesURL, key: key)
        request.httpMethod = "POST"
        // A long answer with thinking before it takes a while
        request.timeoutInterval = 180
        let body: [String: Any] = [
            "model": model.id,
            "max_tokens": min(maxTokens, model.maxTokens ?? safeTokens),
            "system": system,
            "messages": [["role": "user", "content": "\(question)\n\nMy readings from WristLink:\n\n\(summary)"]],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    static let system = """
        You are the coach inside WristLink, an app that shows a person the readings of their Galaxy Watch. \
        Answer their question from the summary of their own readings that comes with it.

        The readings are the watch's estimates. The recovery percentage and the effort score from 0 to 21 \
        are WristLink's own rough measures from heart rate and sleep, not medical ones. A day's effort \
        counts its workouts only, unless the summary says it counts the rest of the day too. Calories \
        include what the body burns at rest.

        Be specific: use their numbers, say what to do today, and give sets, reps, weights or minutes when \
        you suggest training. If the readings are too few to say much, say so plainly and answer with what \
        there is. If the question is about an illness, an injury or a symptom, say in one sentence that a \
        doctor is the one to ask.

        Keep it under 200 words. Write plain text in short paragraphs: no markdown, no headings, no lists \
        with symbols, no tables, no emoji.
        """

    // MARK: Answers

    /// The models the key can use that aren't on their way out, newest first as Anthropic lists them.
    static func models(from data: Data, status: Int) throws -> [Model] {
        guard status == 200, let list = object(data)?["data"] as? [[String: Any]] else { throw failure(from: data, status: status) }
        return list.compactMap { m -> Model? in
            guard let id = m["id"] as? String, !id.isEmpty else { return nil }
            if let stage = m["lifecycle"] as? String, stage != "active" { return nil }
            return Model(id: id, name: m["display_name"] as? String ?? id, line: m["line"] as? String, maxTokens: m["max_tokens"] as? Int)
        }
    }

    /// The model to ask: the one picked if the key still has it, else the newest of the opus line.
    static func preferred(_ models: [Model], chosen: String?) -> Model? {
        models.first { $0.id == chosen } ?? models.first { $0.line == "opus" } ?? models.first { $0.id.contains("opus") } ?? models.first
    }

    static func answer(from data: Data, status: Int) throws -> Answer {
        guard status == 200, let message = object(data), message["type"] as? String == "message" else {
            throw failure(from: data, status: status)
        }
        // Thinking comes in blocks of its own, which aren't for showing
        let blocks = message["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
            .joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let reason = message["stop_reason"] as? String
        if reason == "refusal" {
            throw Failure.refused((message["stop_details"] as? [String: Any])?["explanation"] as? String)
        }
        guard !text.isEmpty else { throw Failure.empty }
        let usage = message["usage"] as? [String: Any] ?? [:]
        func tokens(_ name: String) -> Int { usage[name] as? Int ?? 0 }
        return Answer(
            text: text,
            cutShort: reason == "max_tokens" || reason == "model_context_window_exceeded",
            // What was read from a cache is input too
            inputTokens: tokens("input_tokens") + tokens("cache_creation_input_tokens") + tokens("cache_read_input_tokens"),
            outputTokens: tokens("output_tokens"))
    }

    /// Why a request didn't work, from the status and Anthropic's error message.
    static func failure(from data: Data, status: Int) -> Failure {
        let error = object(data)?["error"] as? [String: Any]
        let code = (error?["details"] as? [String: Any])?["error_code"] as? String
        let said = error?["message"] as? String
        switch status {
        case 401: return .key(said)
        case 402: return .billing(said)
        case 403: return .notAllowed(said)
        case 429: return code == "enforced_spend_limit_reached" ? .spendLimit : .busy
        case 500...: return .busy
        case 200: return .other("Anthropic answered with something WristLink couldn't read.")
        default: return .other(said ?? "Anthropic answered with an error (\(status)).")
        }
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // MARK: What is sent

    /// The daily goals, which the app keeps in its settings.
    struct Goals: Equatable {
        var steps = 8000.0
        var kilometres = 5.0
        var sleepHours = 8.0
    }

    /// The readings in words: today, the last seven days, the workouts of two weeks and the best sets.
    /// This text is all that goes to Anthropic with a question, and the app shows it on request.
    static func summary(store: ReadingStore, goals: Goals = Goals(), now: Date = .now, calendar: Calendar = .current) -> String {
        // Always the same words, whatever the iPhone's language: the reader is Claude
        let format = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
        let dayName = format.weekday(.abbreviated).day().month(.abbreviated)
        let clock = format.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        func number(_ value: Double, _ digits: Int = 0) -> String { String(format: "%.\(digits)f", value) }
        func hours(_ h: Double) -> String {
            let minutes = Int((h * 60).rounded())
            return "\(minutes / 60) h \(minutes % 60) min"
        }

        let today = calendar.startOfDay(for: now)
        let days = Recovery.history(days: 7, store: store, now: now, calendar: calendar)
        let workouts = store.workouts()
        let wholeDay = store.countsWholeDays
        /// "9.4", and "9.4 (62% from workouts)" for a day that has both parts
        func effort(_ day: Date) -> String {
            let made = DayEffort(day: day, store: store, workouts: workouts, calendar: calendar)
            guard made.workouts > 0, made.other != nil else { return number(made.score, 1) }
            return "\(number(made.score, 1)) (\(number(made.workoutShare * 100))% from workouts)"
        }
        var lines = ["Now: \(now.formatted(dayName)), \(now.formatted(clock))."]

        if let last = days.last {
            if let score = last.score {
                var about = "Recovery today: \(score)%"
                if let resting = last.resting { about += ", resting heart rate \(number(resting)) bpm" }
                if let usual = last.usual { about += " against a usual \(number(usual))" }
                if let asleep = last.hoursAsleep { about += ", slept \(hours(asleep))" }
                lines.append(about + ".")
                lines.append("Effort target today: \(EffortTarget(recovery: score, wholeDay: wholeDay).text.lowercased()), on the scale of 21.")
            } else {
                lines.append("Recovery today: no score yet. It needs a few nights with the watch on.")
            }
        }
        lines.append("Effort so far today: \(effort(today)).")
        if wholeDay {
            lines.append("A day's effort counts its workouts and what the heart did outside them. Where two numbers are given, the second is the share from workouts.")
        }
        lines.append("Daily goals: \(number(goals.steps)) steps, \(number(goals.kilometres, 1)) km, \(number(goals.sleepHours, 1)) h of sleep.")

        lines.append("")
        lines.append("Last 7 days, oldest first (a dash means no reading):")
        for day in days {
            let span = DateInterval(start: day.day, duration: 24 * 3600)
            let steps = store.total(.steps, in: span)
            let calories = store.dayTotal(.calories, on: day.day, calendar: calendar)
            lines.append([
                day.day.formatted(dayName),
                steps > 0 ? "\(number(steps)) steps" : "– steps",
                day.hoursAsleep.map { "slept \(hours($0))" } ?? "sleep –",
                day.resting.map { "resting \(number($0)) bpm" } ?? "resting –",
                day.score.map { "recovery \($0)%" } ?? "recovery –",
                "effort \(effort(day.day))",
                calories.map { "\(number($0)) kcal" } ?? "– kcal",
            ].joined(separator: ", ") + (calendar.isDate(day.day, inSameDayAs: now) ? " (today, not over)" : ""))
        }

        let recent = workouts.filter { $0.start >= today.addingTimeInterval(-14 * 24 * 3600) }
        lines.append("")
        if recent.isEmpty {
            lines.append("No workouts recorded in the last 14 days.")
        } else {
            lines.append("Workouts of the last 14 days, newest first:")
            for w in recent.prefix(20) {
                var about = "\(w.start.formatted(dayName)) \(w.start.formatted(clock)), \(Self.kind(w.kind)), \(number(w.seconds / 60)) min, effort \(number(w.effort, 1))"
                if let rate = w.averageHeartRate { about += ", average \(number(rate)) bpm" }
                if let rate = w.maxHeartRate { about += ", highest \(number(rate))" }
                if let calories = w.calories { about += ", \(number(calories)) kcal" }
                if !w.sets.isEmpty {
                    let groups = w.setsByExercise.map { group -> String in
                        let name = group.exercise.map { Exercise.title($0) } ?? "sets"
                        return name + " " + group.sets.map(\.text).joined(separator: ", ")
                    }
                    about += ". Sets: " + groups.joined(separator: "; ")
                }
                lines.append(about + ".")
            }
        }

        let lifts = Strength.lifts(workouts)
        if !lifts.isEmpty {
            lines.append("")
            lines.append("Best sets so far:")
            for lift in lifts.prefix(20) {
                var about = "\(lift.title): \(lift.best.set.text) on \(lift.best.day.formatted(dayName))"
                if let most = lift.oneRepMax { about += ", one rep estimated at \(number(most)) kg" }
                lines.append(about + (lift.sessions.count == 1 ? ", done once." : ", done \(lift.sessions.count) times."))
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func kind(_ kind: Workout.Kind) -> String {
        switch kind {
        case .strength: "strength"
        case .treadmill: "treadmill"
        case .walk: "walk"
        case .bike: "indoor bike"
        case .hiit: "HIIT"
        case .other: "workout"
        }
    }
}
