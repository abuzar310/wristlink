import Foundation

/// Asking Claude about the readings: what is sent, and what comes back. There is no key and no
/// network in this file, only the requests and the reading of the answers, so the checks can run it.
///
/// The requests follow Anthropic's API reference (List Models, Create a Message) and, for the plans,
/// its guide to structured outputs. No model is named here: the app asks which ones the key can use
/// and takes the newest of the "opus" line unless the user picks another.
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
        /// It ran out of room while it was writing plans.
        case unfinished
        /// What came back as plans wasn't plans.
        case mismatch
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
            case .unfinished: "Claude ran out of room before the plans were done. Ask again, or for fewer workouts a week."
            case .mismatch: "The answer didn't come out as plans. Ask again."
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

    // MARK: Plans

    /// What the plans are asked to be. Its words go to Anthropic as they are.
    struct PlanWish: Equatable {
        enum Goal: String, CaseIterable, Identifiable {
            case muscle = "Build muscle", strength = "Get stronger", lean = "Lose fat", fit = "Stay fit"
            var id: String { rawValue }
        }

        enum Place: String, CaseIterable, Identifiable {
            case gym = "Gym", home = "Home, a few weights", body = "No equipment"
            var id: String { rawValue }

            /// As the coach is told.
            var words: String {
                switch self {
                case .gym: "in a gym with barbells, dumbbells and machines"
                case .home: "at home with a few dumbbells and no machines"
                case .body: "with no equipment, only my body's own weight"
                }
            }
        }

        var goal = Goal.muscle
        /// Workouts a week, which is also how many plans are asked for.
        var days = 3
        var minutes = 60
        var place = Place.gym
        /// Anything else, in the user's own words.
        var note = ""

        static let mostDays = 6
        static let noteLength = 200

        var text: String {
            var lines = [
                "Write me \(days == 1 ? "one workout plan" : "\(days) workout plans, one for each day I train in a week").",
                "My aim: \(goal.rawValue.lowercased()). I train \(place.words). Each workout should fit into about \(minutes) minutes.",
            ]
            let more = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !more.isEmpty { lines.append("Also: \(String(more.prefix(Self.noteLength)))") }
            return lines.joined(separator: "\n")
        }
    }

    /// The plans as Claude wrote them, checked against what the app and the watch can hold.
    struct PlanAnswer: Equatable {
        struct Day: Equatable, Identifiable {
            var plan: Plan
            /// One sentence on what the day trains.
            let about: String
            var id: Plan.ID { plan.id }
        }

        let days: [Day]
        /// How to lay them out over the week.
        let note: String
        let inputTokens, outputTokens: Int
    }

    /// Room for the plans and for the thinking a model does before them.
    static let planTokens = 12_000
    /// A name fits the plan screen's field and the watch's row.
    static let planNameLength = 30

    /// The exercises a plan can have, as the coach is given them: the watch's own list by muscle,
    /// without the catch-all at its end.
    static var planExercises: [(name: String, exercises: [Exercise])] {
        Exercise.groups.filter { $0.exercises != [.other] }
    }

    /// All that goes to Anthropic when plans are asked for. The app shows it on request.
    static func planQuestion(wish: PlanWish, summary: String) -> String {
        let list = planExercises.map { group in
            "\(group.name): " + group.exercises.map { "\($0.rawValue) \($0.title)" }.joined(separator: ", ")
        }
        return "\(wish.text)\n\nThe exercises a plan can have, by number:\n\(list.joined(separator: "\n"))\n\nMy readings from WristLink:\n\n\(summary)"
    }

    /// Asks for plans as JSON that follows [planSchema]. Thinking and effort are left at the model's own.
    static func planRequest(key: String, model: Model, summary: String, wish: PlanWish) -> URLRequest {
        var request = signed(messagesURL, key: key)
        request.httpMethod = "POST"
        // Several plans with thinking before them take a while
        request.timeoutInterval = 240
        let format: [String: Any] = ["type": "json_schema", "schema": planSchema]
        let body: [String: Any] = [
            "model": model.id,
            "max_tokens": min(planTokens, model.maxTokens ?? safeTokens),
            "system": planSystem,
            "messages": [["role": "user", "content": planQuestion(wish: wish, summary: summary)]],
            "output_config": ["format": format],
        ]
        // The answer's keys come in the order of the schema's, which is the alphabet's here: see planSchema
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    /// The shape of the answer. Anthropic's rules for such a schema: every object lists all its keys
    /// as required and allows no others, and numbers can't be given limits, so those are checked when
    /// the answer is read. The keys are named so that their alphabetical order, which is how they are
    /// sent, ends each plan and each line on a short value and not on a sentence: that is what
    /// Anthropic advises for the items of a list.
    static var planSchema: [String: Any] {
        func text(_ about: String) -> [String: Any] { ["type": "string", "description": about] }
        func list(of items: [String: Any]) -> [String: Any] { ["type": "array", "items": items] }
        func shape(_ properties: [String: Any]) -> [String: Any] {
            ["type": "object", "properties": properties, "required": properties.keys.sorted(), "additionalProperties": false]
        }
        let whole: [String: Any] = ["type": "integer"]
        let exercise: [String: Any] = [
            "type": "integer", "enum": planExercises.flatMap(\.exercises).map(\.rawValue),
            "description": "The number of the exercise in the list.",
        ]
        let kg: [String: Any] = ["type": ["number", "null"], "description": "The weight in kilograms, or null for none."]
        let line = shape(["exercise": exercise, "kg": kg, "reps": whole, "sets": whole])
        let plan = shape([
            "about": text("One short sentence on what this day trains."), "lines": list(of: line), "name": text("Short, such as Push day."),
        ])
        return shape(["note": text("Two or three sentences on how to use the plans in the week."), "plans": list(of: plan)])
    }

    static let planSystem = """
        You are the coach inside WristLink, an app that shows a person the readings of their Galaxy Watch. \
        Write strength workout plans for them. The watch leads them through a plan set by set, so a plan is \
        a list of lines: an exercise, how many sets, how many reps, and a weight.

        Go by what they ask for and by their own numbers in the summary that comes with it. Use only \
        exercises from the list they give, by number. Where their best sets show what they can lift, start \
        a little under that for the reps you plan, in steps of 2.5 kg. Where nothing shows it, give no \
        weight rather than guess one: the watch then starts from what they last used. Give no weight for \
        an exercise done with the body's own weight. If they have plans already, write ones that go with \
        what they ask for now, under names they don't have yet.

        Write one plan for each training day they ask for, each with a short name of 30 characters at \
        most. A plan has 4 to 8 lines, with 1 to 6 sets and 1 to 30 reps, and fits the time they have. \
        The note is two or three plain sentences on how to lay the plans out over the week and when to add \
        weight. Write plain text in it: no markdown, no lists, no emoji.

        The readings are the watch's estimates and WristLink's own rough measures, not medical ones. If \
        they mention an illness, an injury or a symptom, plan around it with care, and say in the note that \
        a doctor is the one to ask.
        """

    /// Reads the plans out of an answer: at most [most] of them, each within what the watch keeps.
    /// A line whose exercise isn't on the list is left out, and so is a plan left without lines.
    static func plans(from data: Data, status: Int, most: Int = PlanCode.maxPlans) throws -> PlanAnswer {
        guard status == 200, let message = object(data), message["type"] as? String == "message" else {
            throw failure(from: data, status: status)
        }
        let reason = message["stop_reason"] as? String
        if reason == "refusal" {
            throw Failure.refused((message["stop_details"] as? [String: Any])?["explanation"] as? String)
        }
        if reason == "max_tokens" || reason == "model_context_window_exceeded" { throw Failure.unfinished }
        // Only an answer that ended by itself is whole: "schema_enforcement_failed" is one that isn't
        guard reason == "end_turn" else { throw Failure.mismatch }
        let blocks = message["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard let written = object(Data(text.utf8)), let list = written["plans"] as? [[String: Any]] else { throw Failure.mismatch }

        let allowed = Set(planExercises.flatMap(\.exercises).map(\.rawValue))
        var days: [PlanAnswer.Day] = []
        for entry in list {
            let items = (entry["lines"] as? [[String: Any]] ?? []).compactMap { line -> Plan.Item? in
                guard let exercise = line["exercise"] as? Int, allowed.contains(exercise),
                      let sets = line["sets"] as? Int, let reps = line["reps"] as? Int else { return nil }
                var kg = (line["kg"] as? Double).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                // Plates come in halves of a kilogram at the smallest
                kg = kg.map { max(0.5, (min($0, PlanCode.maxKg) * 2).rounded() / 2) }
                return Plan.Item(exercise: exercise, sets: min(max(sets, 1), PlanCode.maxSets), reps: min(max(reps, 1), PlanCode.maxReps), kg: kg)
            }
            guard !items.isEmpty else { continue }
            let name = String((entry["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(planNameLength))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            days.append(PlanAnswer.Day(
                plan: Plan(name: name.isEmpty ? "Plan \(days.count + 1)" : name, items: Array(items.prefix(PlanCode.maxItems))),
                about: (entry["about"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
            if days.count == max(most, 1) { break }
        }
        guard !days.isEmpty else { throw Failure.mismatch }
        let usage = message["usage"] as? [String: Any] ?? [:]
        func tokens(_ name: String) -> Int { usage[name] as? Int ?? 0 }
        return PlanAnswer(
            days: days,
            note: (written["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            inputTokens: tokens("input_tokens") + tokens("cache_creation_input_tokens") + tokens("cache_read_input_tokens"),
            outputTokens: tokens("output_tokens"))
    }

    // MARK: What is sent

    /// The daily goals, which the app keeps in its settings.
    struct Goals: Equatable {
        var steps = 8000.0
        var kilometres = 5.0
        var sleepHours = 8.0
    }

    /// The readings in words: today, the last seven days, the workouts of two weeks, the best sets and
    /// the workout plans. This text is all that goes to Anthropic with a question, and the app shows it
    /// on request.
    static func summary(store: ReadingStore, goals: Goals = Goals(), plans: [Plan] = [], now: Date = .now, calendar: Calendar = .current) -> String {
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

        let written = plans.filter { !$0.items.isEmpty }
        if !written.isEmpty {
            lines.append("")
            lines.append("Workout plans in the app, which the watch leads through set by set:")
            for plan in written.prefix(PlanCode.maxPlans) {
                lines.append("\(plan.title): " + plan.items.map { "\($0.title) \($0.text)" }.joined(separator: "; ") + ".")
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
