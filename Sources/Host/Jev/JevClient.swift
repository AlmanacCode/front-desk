// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Persistent opt-in settings for Jev (TypeSafe AI's fast System-1 decision model).
/// Disabled by default for open-source users; activates when toggled in Settings or via `TYPESAFE_API_KEY`.
struct JevConfig: Sendable, Equatable {
    static let enabledKey = "frontDesk.useJev"
    static let apiKeyKey = "frontDesk.jevAPIKey"
    static let defaultModel = "jev-1.14.0"
    static let defaultEndpoint = "https://api.typesafe.ai/v1/systemone"

    let enabled: Bool
    let apiKey: String
    let model: String
    let endpoint: String

    var isReady: Bool {
        enabled && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func load(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> JevConfig {
        let storedKey = defaults.string(forKey: apiKeyKey)
        let envKey = environment["TYPESAFE_API_KEY"]
        let resolvedKey: String
        if let storedKey, !storedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedKey = storedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let envKey, !envKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedKey = envKey.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolvedKey = ""
        }

        let enabled: Bool
        if defaults.object(forKey: enabledKey) != nil {
            enabled = defaults.bool(forKey: enabledKey)
        } else {
            enabled = !resolvedKey.isEmpty
        }

        let model = environment["TYPESAFE_JEV_MODEL"] ?? defaultModel
        let endpoint = environment["TYPESAFE_JEV_ENDPOINT"] ?? defaultEndpoint
        return JevConfig(enabled: enabled, apiKey: resolvedKey, model: model, endpoint: endpoint)
    }

    static func save(enabled: Bool, apiKey: String? = nil, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
        if let apiKey {
            defaults.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: apiKeyKey)
        }
    }
}

struct JevChoice: Sendable, Equatable {
    let choice: String
    let confidence: Double
    let probabilities: [String: Double]
}

struct JevBox: Sendable, Equatable {
    let left: Double
    let top: Double
    let right: Double
    let bottom: Double
    let confidence: Double

    func centerPoint(viewportWidth: Double, viewportHeight: Double) -> ScreenshotPoint {
        let cx = ((left + right) / 2.0) * viewportWidth
        let cy = ((top + bottom) / 2.0) * viewportHeight
        return ScreenshotPoint(x: cx, y: cy)
    }
}

/// Thin HTTP client for TypeSafe AI's System-1 Jev decision API (`choice`, `noul`, `box`).
struct JevClient: Sendable {
    let config: JevConfig

    init(config: JevConfig = .load()) {
        self.config = config
    }

    func choose(
        state: String,
        instructions: String,
        criteria: [String: String]
    ) async -> Result<JevChoice, Problem> {
        let question: JSONValue = .object([
            "type": .string("choice"),
            "instructions": .string(instructions),
            "criteria": .object(criteria.mapValues(JSONValue.string)),
        ])
        switch await decide(state: .string(state), questions: ["pick": question], includeVisionHeader: false) {
        case .failure(let problem):
            return .failure(problem)
        case .success(let answers):
            guard case .object(let answer) = answers["pick"],
                case .string(let choice) = answer["choice"]
            else {
                return .failure(Problem(.internalError, detail: "Jev did not return a choice answer."))
            }
            let confidence: Double
            if let parsed = answer["confidence"]?.numberValue {
                confidence = parsed
            } else {
                confidence = 0
            }
            var probs: [String: Double] = [:]
            if case .object(let rawProbs) = answer["probabilities"] {
                for (k, v) in rawProbs {
                    if let n = v.numberValue { probs[k] = n }
                }
            }
            return .success(JevChoice(choice: choice, confidence: confidence, probabilities: probs))
        }
    }

    func verify(state: String, assertion: String) async -> Result<Double, Problem> {
        let question: JSONValue = .object([
            "type": .string("noul"),
            "instructions": .string(assertion),
        ])
        switch await decide(state: .string(state), questions: ["check": question], includeVisionHeader: false) {
        case .failure(let problem):
            return .failure(problem)
        case .success(let answers):
            guard case .object(let answer) = answers["check"],
                let probability = answer["noul"]?.numberValue
            else {
                return .failure(Problem(.internalError, detail: "Jev did not return a calibrated probability."))
            }
            return .success(probability)
        }
    }

    func locate(
        imageBase64: String,
        mimeType: String = "image/jpeg",
        instructions: String
    ) async -> Result<JevBox, Problem> {
        let stateValue: JSONValue = .array([
            .object([
                "type": .string("image_url"),
                "image_url": .object([
                    "url": .string("data:\(mimeType);base64,\(imageBase64)")
                ]),
            ])
        ])
        let question: JSONValue = .object([
            "type": .string("box"),
            "instructions": .string(instructions),
        ])
        switch await decide(state: stateValue, questions: ["target": question], includeVisionHeader: true) {
        case .failure(let problem):
            return .failure(problem)
        case .success(let answers):
            guard case .object(let answer) = answers["target"],
                case .object(let box) = answer["box"],
                let left = box["left"]?.numberValue,
                let top = box["top"]?.numberValue,
                let right = box["right"]?.numberValue,
                let bottom = box["bottom"]?.numberValue
            else {
                return .failure(Problem(.internalError, detail: "Jev did not return bounding box coordinates."))
            }
            let confidence: Double
            if let parsed = answer["confidence"]?.numberValue {
                confidence = parsed
            } else {
                confidence = 0
            }
            return .success(JevBox(left: left, top: top, right: right, bottom: bottom, confidence: confidence))
        }
    }

    func decide(
        state: JSONValue,
        questions: [String: JSONValue],
        includeVisionHeader: Bool
    ) async -> Result<[String: JSONValue], Problem> {
        guard config.isReady else {
            return .failure(
                Problem(
                    .invalidCommand,
                    detail: "Jev is not enabled. Turn on Use Jev in Front Desk Settings or set TYPESAFE_API_KEY."))
        }
        guard let url = URL(string: config.endpoint) else {
            return .failure(Problem(.invalidCommand, detail: "Invalid Jev endpoint URL."))
        }
        let bodyValue: JSONValue = .object([
            "model": .string(config.model),
            "state": state,
            "questions": .object(questions),
        ])
        let bodyData: Data
        do {
            bodyData = try WireCoding.encodeLine(bodyValue)
        } catch {
            return .failure(Problem(.internalError, detail: "Could not encode Jev request."))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if includeVisionHeader {
            request.setValue("true", forHTTPHeaderField: "TypeSafe-Danger-Zone-Images")
        }

        let responseData: Data
        let response: URLResponse
        do {
            (responseData, response) = try await URLSession.shared.data(for: request)
        } catch {
            return .failure(Problem(.internalError, detail: "Could not reach the Jev decision endpoint."))
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            return .failure(Problem(.internalError, detail: "Jev returned HTTP \(http.statusCode)."))
        }

        let decoded: JSONValue
        do {
            decoded = try WireCoding.decode(JSONValue.self, from: responseData)
        } catch {
            return .failure(Problem(.internalError, detail: "Could not decode Jev response JSON."))
        }

        guard case .object(let root) = decoded, case .object(let answers) = root["answers"] else {
            return .failure(Problem(.internalError, detail: "Jev response had no answers object."))
        }
        return .success(answers)
    }
}
