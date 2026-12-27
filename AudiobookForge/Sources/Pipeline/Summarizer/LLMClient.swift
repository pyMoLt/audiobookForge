import Foundation
import Security

/// Stores the API key for a user-configured OpenAI-compatible endpoint in the
/// macOS login keychain so secrets never land in settings.json.
enum CustomEndpointKeychain {
    private static let service = "AudiobookForge.CustomLLM"
    private static let account = "apiKey"
    private static let visionAccount = "visionApiKey"

    /// Test hooks: replace keychain lookup.
    nonisolated(unsafe) static var keyOverride: String??
    nonisolated(unsafe) static var visionKeyOverride: String??

    static var apiKey: String? {
        if let keyOverride { return keyOverride }
        return read(account: account)
    }

    static var hasKey: Bool { apiKey?.isEmpty == false }

    static func save(_ key: String) throws {
        try save(key, account: account)
    }

    static func delete() {
        delete(account: account)
    }

    static var visionAPIKey: String? {
        if let visionKeyOverride { return visionKeyOverride }
        return read(account: visionAccount)
    }

    static var hasVisionKey: Bool { visionAPIKey?.isEmpty == false }

    static func saveVision(_ key: String) throws {
        try save(key, account: visionAccount)
    }

    static func deleteVision() {
        delete(account: visionAccount)
    }

    private static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    private static func save(_ key: String, account: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        delete(account: account)
        guard !trimmed.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(trimmed.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    private static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Whether the model should reason ("think") before answering. Sent via the
/// generic `chat_template_kwargs.enable_thinking` switch that oMLX forwards
/// to every model's chat template, so it keeps working for future models
/// without any model-specific code here. `.modelDefault` sends nothing and
/// leaves the decision to the server's per-model preset.
enum LLMThinkingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case modelDefault
    case on
    case off

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .modelDefault: return L("Modell-Standard")
        case .on: return L("An")
        case .off: return L("Aus")
        }
    }
}

/// User-defined parameter sent with LLM requests — either inside
/// `chat_template_kwargs` (for future template flags) or at the top level of
/// the OpenAI-compatible JSON request body (for future sampling/reasoning knobs).
struct CustomChatKwarg: Codable, Identifiable, Equatable, Sendable {
    enum ValueType: String, Codable, CaseIterable, Identifiable, Sendable {
        case bool
        case int
        case double
        case string
        case json

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .bool: return L("Bool")
            case .int: return L("Ganzzahl")
            case .double: return L("Zahl")
            case .string: return L("Text")
            case .json: return "JSON"
            }
        }
    }

    enum Placement: String, Codable, CaseIterable, Identifiable, Sendable {
        case chatTemplateKwargs
        case topLevelBody

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .chatTemplateKwargs: return "chat_template_kwargs"
            case .topLevelBody: return L("Request-Body")
            }
        }
    }

    var id: UUID = UUID()
    var key: String
    var valueType: ValueType = .bool
    var rawValue: String = "false"
    var placement: Placement = .chatTemplateKwargs
    var isEnabled: Bool = true

    /// Converts `rawValue` to a JSONSerialization-compatible value, or nil if invalid.
    func parsedJSONValue() -> Any? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch valueType {
        case .bool:
            let lower = trimmed.lowercased()
            if ["true", "1", "yes", "ja", "on", "an"].contains(lower) { return true }
            if ["false", "0", "no", "nein", "off", "aus"].contains(lower) { return false }
            return nil
        case .int:
            return Int(trimmed)
        case .double:
            return Double(trimmed.replacingOccurrences(of: ",", with: "."))
        case .string:
            return rawValue
        case .json:
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        }
    }
}

/// Per-provider generation parameters. Every sampling field is optional on
/// purpose: `nil` means "don't send it", which makes oMLX (and LM Studio)
/// apply the preset configured for whichever model is loaded. That keeps
/// models swappable — the app never bakes in values tuned for one model —
/// while still letting the user override any single parameter.
struct LLMGenerationOptions: Codable, Sendable, Equatable {
    var temperature: Double?
    var topP: Double?
    var topK: Int?
    var minP: Double?
    var presencePenalty: Double?
    var repetitionPenalty: Double?
    var seed: Int?
    /// nil = automatic (sized from the input length and thinking budget,
    /// see `LLMClient.automaticMaxTokens`), not the server default — a
    /// server preset like oMLX's `max_tokens: 10000` would otherwise
    /// silently truncate the summary of a long batch.
    var maxOutputTokens: Int?
    /// Sends no output limit at all, so the server's own applies. Off by
    /// default because of the truncation described above.
    var usesServerMaxTokens: Bool = false
    var thinkingMode: LLMThinkingMode = .modelDefault
    /// Upper bound for reasoning tokens when thinking is on. 0 = unlimited.
    /// Kept >= `LLMGenerationOptions.minimumThinkingBudget`: verified against
    /// oMLX 0.7.0 that a tiny budget makes the model continue its reasoning
    /// inside the visible answer, which would end up being narrated.
    var thinkingBudgetTokens: Int = 4096
    /// Optional OpenAI-style reasoning depth ("low", "medium", "high", "xhigh") for
    /// models whose template understands it. Empty = not sent.
    var reasoningEffort: String = ""
    /// Optional `chat_template_kwargs.preserve_thinking` switch (Qwen 4 / hybrid
    /// reasoning models): nil = template default, true/false = explicitly sent.
    var preserveThinking: Bool? = nil
    /// Arbitrary future-proof parameters sent in `chat_template_kwargs` or top-level body.
    var customChatKwargs: [CustomChatKwarg] = []

    static let minimumThinkingBudget = 1024

    init() {}

    private enum CodingKeys: String, CodingKey {
        case temperature, topP, topK, minP, presencePenalty, repetitionPenalty, seed
        case maxOutputTokens, usesServerMaxTokens, thinkingMode, thinkingBudgetTokens, reasoningEffort, preserveThinking, customChatKwargs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LLMGenerationOptions()
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        topP = try c.decodeIfPresent(Double.self, forKey: .topP)
        topK = try c.decodeIfPresent(Int.self, forKey: .topK)
        minP = try c.decodeIfPresent(Double.self, forKey: .minP)
        presencePenalty = try c.decodeIfPresent(Double.self, forKey: .presencePenalty)
        repetitionPenalty = try c.decodeIfPresent(Double.self, forKey: .repetitionPenalty)
        seed = try c.decodeIfPresent(Int.self, forKey: .seed)
        maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        usesServerMaxTokens = try c.decodeIfPresent(Bool.self, forKey: .usesServerMaxTokens) ?? d.usesServerMaxTokens
        thinkingMode = try c.decodeIfPresent(LLMThinkingMode.self, forKey: .thinkingMode) ?? d.thinkingMode
        thinkingBudgetTokens = try c.decodeIfPresent(Int.self, forKey: .thinkingBudgetTokens) ?? d.thinkingBudgetTokens
        reasoningEffort = try c.decodeIfPresent(String.self, forKey: .reasoningEffort) ?? d.reasoningEffort
        preserveThinking = try c.decodeIfPresent(Bool.self, forKey: .preserveThinking)
        customChatKwargs = try c.decodeIfPresent([CustomChatKwarg].self, forKey: .customChatKwargs) ?? d.customChatKwargs
    }

    /// Only when thinking is explicitly on; otherwise the server decides.
    var effectiveThinkingBudget: Int? {
        guard thinkingMode == .on, thinkingBudgetTokens > 0 else { return nil }
        return max(thinkingBudgetTokens, Self.minimumThinkingBudget)
    }

    /// Tokens kept free for reasoning. Without a known budget a generous
    /// share, but never more than a quarter of a small context window.
    func thinkingReserve(contextWindow: Int?) -> Int {
        guard thinkingMode != .off else { return 0 }
        if let budget = effectiveThinkingBudget { return budget }
        guard let contextWindow, contextWindow > 0 else { return 16384 }
        return min(16384, contextWindow / 4)
    }
}

/// Reusable per-model-family settings profile matched by a naming schema:
/// e.g. schema `"qwen4"` matches `"Qwen4-35B-A3B-UD-MLX-4bit"`, `"minimax"`
/// matches `"MiniMax-M2-4bit"`. Overrides global provider generation options
/// whenever enabled and matched (unless the user explicitly chose global for
/// that model).
struct LLMModelProfile: Codable, Identifiable, Sendable, Equatable {
    var id: UUID = UUID()
    var name: String
    /// Case-/separator-insensitive schema pattern matched against model IDs.
    var schemaPattern: String
    var options: LLMGenerationOptions
    var isEnabled: Bool = true

    /// Normalizes a model ID or schema by lowercasing and stripping non-alphanumerics
    /// so `"qwen4"` matches `"Qwen-4-35B-A3B"` and `"qwen4-mlx"`.
    static func normalize(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    func matches(modelID: String) -> Bool {
        let needle = Self.normalize(schemaPattern)
        let haystack = Self.normalize(modelID)
        guard !needle.isEmpty, !haystack.isEmpty else { return false }
        return haystack.contains(needle)
    }

    /// Infers a clean naming schema from any model ID (e.g. `"mlx-community/Qwen4-35B-A3B-4bit"` → `"qwen4"`,
    /// `"MiniMax-M2-bf16"` → `"minimax"`, `"Qwen3.6-35B-A3B"` → `"qwen3"`).
    static func inferredSchema(from modelID: String) -> String {
        let base = modelID.split(separator: "/").last.map(String.init) ?? modelID
        let norm = normalize(base)
        let knownFamilies: [(prefix: String, schema: String)] = [
            ("qwen4", "qwen4"),
            ("qwen3", "qwen3"),
            ("qwen2", "qwen2"),
            ("minimax", "minimax"),
            ("deepseek", "deepseek"),
            ("llama4", "llama4"),
            ("llama3", "llama3"),
            ("gemma3", "gemma3"),
            ("gemma2", "gemma2"),
            ("mistral", "mistral"),
            ("glm", "glm"),
            ("kimi", "kimi"),
            ("gptoss", "gpt-oss"),
        ]
        for family in knownFamilies where norm.contains(family.prefix) {
            return family.schema
        }
        // Generic fallback: leading word/token before size/quant markers.
        let tokens = base.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let stopTokens: Set<String> = ["mlx", "gguf", "4bit", "8bit", "bf16", "fp16", "q4", "q8", "ud", "instruct", "chat", "it", "thinking"]
        let filtered = tokens.prefix { token in
            !stopTokens.contains(token) && !(token.hasSuffix("b") && token.dropLast().allSatisfy(\.isNumber))
        }
        return filtered.prefix(2).joined(separator: "-")
    }

    /// Compact summary of key overrides shown in the profile list row.
    var summary: String {
        var parts: [String] = []
        switch options.thinkingMode {
        case .off: parts.append("No-Think")
        case .on: parts.append(options.reasoningEffort.isEmpty ? "Thinking" : "Thinking (\(options.reasoningEffort))")
        case .modelDefault: parts.append(L("Thinking: Standard"))
        }
        if let preserve = options.preserveThinking {
            parts.append(preserve ? "preserve_thinking" : "no preserve")
        }
        if let t = options.temperature { parts.append(String(format: "Temp %.2f", t)) }
        if let p = options.topP { parts.append(String(format: "Top P %.2f", p)) }
        if let pp = options.presencePenalty { parts.append(String(format: "Presence %.1f", pp)) }
        let enabledCustom = options.customChatKwargs.filter { $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }.count
        if enabledCustom > 0 { parts.append("+\(enabledCustom) Kwargs") }
        return parts.joined(separator: " · ")
    }

    /// Built-in recommended presets for well-known model families (offered when a
    /// matching model is connected or via "+ Vorlage hinzufügen").
    static let builtInTemplates: [LLMModelProfile] = [
        {
            var opts = LLMGenerationOptions()
            opts.thinkingMode = .off
            opts.preserveThinking = false
            opts.temperature = 0.7
            opts.topP = 0.80
            opts.topK = 20
            opts.minP = 0.0
            opts.presencePenalty = 1.5
            opts.repetitionPenalty = 1.0
            return LLMModelProfile(name: "Qwen 4 · Instruct (No-Think)", schemaPattern: "qwen4", options: opts)
        }(),
        {
            var opts = LLMGenerationOptions()
            opts.thinkingMode = .on
            opts.reasoningEffort = "high"
            opts.preserveThinking = false
            opts.temperature = 1.0
            opts.topP = 0.95
            opts.topK = 20
            opts.minP = 0.0
            opts.presencePenalty = 0.0
            opts.repetitionPenalty = 1.0
            return LLMModelProfile(name: "Qwen 4 · Thinking", schemaPattern: "qwen4", options: opts)
        }(),
        {
            var opts = LLMGenerationOptions()
            opts.thinkingMode = .off
            opts.preserveThinking = false
            opts.temperature = 0.7
            opts.topP = 0.80
            opts.topK = 20
            opts.minP = 0.0
            opts.presencePenalty = 1.5
            opts.repetitionPenalty = 1.0
            return LLMModelProfile(name: "Qwen 3 · Instruct (No-Think)", schemaPattern: "qwen3", options: opts)
        }(),
        {
            var opts = LLMGenerationOptions()
            opts.thinkingMode = .off
            opts.temperature = 0.6
            opts.topP = 0.90
            opts.presencePenalty = 0.0
            return LLMModelProfile(name: "MiniMax", schemaPattern: "minimax", options: opts)
        }(),
        {
            var opts = LLMGenerationOptions()
            opts.thinkingMode = .on
            opts.reasoningEffort = "medium"
            opts.temperature = 0.6
            opts.topP = 0.95
            return LLMModelProfile(name: "DeepSeek", schemaPattern: "deepseek", options: opts)
        }(),
    ]

    /// Best built-in template matching a model ID (nil when no known family matches).
    static func recommendedTemplate(for modelID: String) -> LLMModelProfile? {
        builtInTemplates.first { $0.matches(modelID: modelID) }
    }
}

/// Model presets as configured on the server side (currently: oMLX's
/// `model_settings.json`). Shown next to each setting so "Modell-Standard"
/// is not a black box, and copyable into overrides.
struct LLMServerPreset: Sendable, Equatable {
    var temperature: Double?
    var topP: Double?
    var topK: Int?
    var minP: Double?
    var presencePenalty: Double?
    var repetitionPenalty: Double?
    var maxTokens: Int?
    var maxContextWindow: Int?
    var enableThinking: Bool?
    var thinkingBudgetTokens: Int?

    /// Reads `<oMLX base path>/model_settings.json`. The base path follows
    /// oMLX's own bootstrap file, falling back to `~/.omlx`.
    static func readOMLXPreset(modelID: String) -> LLMServerPreset? {
        let fileManager = FileManager.default
        let url = OMLXLocalConfig.basePath.appendingPathComponent("model_settings.json")
        guard fileManager.fileExists(atPath: url.path), let data = try? Data(contentsOf: url) else { return nil }
        return parseOMLXModelSettings(data, modelID: modelID)
    }

    static func parseOMLXModelSettings(_ data: Data, modelID: String) -> LLMServerPreset? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [String: Any] else { return nil }
        let entry = (models[modelID] as? [String: Any])
            ?? models.first(where: { $0.key.caseInsensitiveCompare(modelID) == .orderedSame })?.value as? [String: Any]
        guard let entry else { return nil }

        func double(_ key: String) -> Double? { (entry[key] as? NSNumber)?.doubleValue }
        func int(_ key: String) -> Int? { (entry[key] as? NSNumber)?.intValue }

        var preset = LLMServerPreset()
        preset.temperature = double("temperature")
        preset.topP = double("top_p")
        preset.topK = int("top_k")
        preset.minP = double("min_p")
        preset.presencePenalty = double("presence_penalty")
        preset.repetitionPenalty = double("repetition_penalty")
        if let maxTokens = int("max_tokens"), maxTokens > 0 { preset.maxTokens = maxTokens }
        preset.maxContextWindow = int("max_context_window")
        preset.enableThinking = entry["enable_thinking"] as? Bool
        if (entry["thinking_budget_enabled"] as? Bool) == true { preset.thinkingBudgetTokens = int("thinking_budget_tokens") }
        return preset
    }
}

struct LLMModelInfo: Sendable, Equatable, Hashable {
    let id: String
    /// Context window the server reports (oMLX: `max_model_len`, LM Studio:
    /// not part of /v1/models). nil = unknown.
    let contextWindow: Int?
}

struct LLMCompletion: Sendable {
    let content: String
    let finishReason: String?
    let promptTokens: Int?
    let completionTokens: Int?
    let reasoningTokens: Int?
    let durationSeconds: Double

    var wasTruncated: Bool { finishReason == "length" }

    var tokensPerSecond: Double? {
        guard let completionTokens, durationSeconds > 0 else { return nil }
        return Double(completionTokens) / durationSeconds
    }
}

enum LLMPurpose: Sendable {
    case summary
    case vision
}

/// The one place that talks to an OpenAI-compatible chat endpoint. Builds
/// the request body from the active provider's `LLMGenerationOptions` and
/// cleans up the response (reasoning stripped, usage parsed).
struct LLMClient: Sendable {
    let settings: AppSettings
    let serverPreset: LLMServerPreset?
    let providerOverride: LLMProviderID?
    let baseURLOverride: String?
    let apiKeyOverride: String?

    init(
        settings: AppSettings,
        serverPreset: LLMServerPreset? = nil,
        providerOverride: LLMProviderID? = nil,
        baseURLOverride: String? = nil,
        apiKeyOverride: String? = nil
    ) {
        self.settings = settings
        self.providerOverride = providerOverride
        self.baseURLOverride = baseURLOverride
        self.apiKeyOverride = apiKeyOverride
        let effectiveProvider = providerOverride ?? settings.llmProvider
        self.serverPreset = serverPreset ?? (effectiveProvider == .omlx ? LLMServerPreset.readOMLXPreset(modelID: settings.activeLLMModel) : nil)
    }

    /// Client configured for the active vision endpoint (either shared with the
    /// main LLM backend or targeting the separate vision endpoint in Settings).
    static func forVision(settings: AppSettings) -> LLMClient {
        guard settings.visionEndpointMode == .separate else {
            return LLMClient(settings: settings)
        }
        return LLMClient(
            settings: settings,
            serverPreset: nil,
            providerOverride: settings.effectiveVisionProvider,
            baseURLOverride: settings.effectiveVisionBaseURL,
            apiKeyOverride: settings.effectiveVisionAPIKey
        )
    }

    var effectiveProvider: LLMProviderID { providerOverride ?? settings.llmProvider }
    var effectiveBaseURL: String { baseURLOverride ?? settings.activeLLMBaseURL }
    var effectiveAPIKey: String { apiKeyOverride ?? settings.activeLLMAPIKey }

    var options: LLMGenerationOptions { settings.activeGenerationOptions }

    // MARK: Models

    func listModels() async throws -> [LLMModelInfo] {
        guard let url = endpoint("models") else { throw SummarizerError.badResponse("Ungültige Basis-URL") }
        var request = URLRequest(url: url, timeoutInterval: max(1, settings.llmConnectionTimeoutSeconds))
        applyAuth(&request)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw SummarizerError.endpointUnreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SummarizerError.badResponse("HTTP-Status \((response as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        struct ModelsResponse: Decodable {
            struct Model: Decodable { let id: String; let max_model_len: Int? }
            let data: [Model]
        }
        let decoded = try JSONDecoder().decode(ModelsResponse.self, from: data)
        return decoded.data.map { LLMModelInfo(id: $0.id, contextWindow: $0.max_model_len) }
    }

    /// Context window of the active model: manual setting first, then what
    /// the server reports, then the oMLX preset file.
    func activeContextWindow() async -> Int? {
        if settings.llmContextLimitTokens > 0 { return settings.llmContextLimitTokens }
        if let models = try? await listModels(),
           let match = models.first(where: { $0.id == settings.activeLLMModel }),
           let window = match.contextWindow {
            return window
        }
        if settings.llmProvider == .omlx {
            return LLMServerPreset.readOMLXPreset(modelID: settings.activeLLMModel)?.maxContextWindow
        }
        return nil
    }

    // MARK: Model choice

    /// Picks a sensible chat model when none is configured: first a model
    /// whose normalized ID starts with the hint (e.g. the LM Studio ID
    /// "qwen3.6-35b-a3b-ud-mlx" matches oMLX's "Qwen3.6-35B-A3B-UD-MLX-4bit"),
    /// otherwise the first model that isn't obviously a speech, embedding,
    /// reranker or tokenizer model. Name-based only, so it keeps working
    /// for models the app has never heard of.
    static func preferredModel(from ids: [String], hint: String) -> String? {
        func normalized(_ value: String) -> String { value.lowercased().filter { $0.isLetter || $0.isNumber } }
        let hintKey = normalized(hint)
        if !hintKey.isEmpty, let match = ids.first(where: { normalized($0).hasPrefix(hintKey) || hintKey.hasPrefix(normalized($0)) }) {
            return match
        }
        let nonChatMarkers = ["tts", "embed", "rerank", "tokenizer", "omnivoice", "voxcpm", "chatterbox", "whisper", "kokoro", "parakeet", "markitdown"]
        return ids.first { id in
            let lower = id.lowercased()
            return !nonChatMarkers.contains { lower.contains($0) }
        }
    }

    // MARK: Request building

    /// Rough, deliberately conservative token estimate (≈3 characters per
    /// token covers German and English prose; real tokenizers usually do
    /// slightly better, so this errs on the side of larger reservations).
    static func estimatedTokens(forCharacters characters: Int) -> Int {
        max(1, characters / 3)
    }

    /// Output allowance when no explicit max is configured: a dense
    /// summary of N input tokens rarely needs more than ~60% of N, plus the
    /// thinking budget (or a generous reserve if thinking is unbounded),
    /// clamped to what fits in the context window.
    /// Output ceiling relative to the input tokens (see automaticMaxTokens).
    static let outputAllowanceRatio = 1.25

    static func automaticMaxTokens(inputCharacters: Int, options: LLMGenerationOptions, contextWindow: Int?) -> Int {
        let inputTokens = estimatedTokens(forCharacters: inputCharacters)
        // 1.25x the input: measured (Time Machine, Qwen3.6-35B on
        // oMLX, EN source -> DE output) the "condensed" text came out at
        // 1.06x the input characters; with the former 0.6x, 16 of 41 answers
        // hit the limit and were thrown away and regenerated in halves
        // (~1/3 of the LLM time). max_tokens is only a ceiling, so a generous
        // value costs nothing when the model stops earlier.
        var allowance = max(2048, Int(Double(inputTokens) * Self.outputAllowanceRatio))
        allowance += options.thinkingReserve(contextWindow: contextWindow)
        if let contextWindow, contextWindow > 0 {
            let room = contextWindow - inputTokens - 1024
            if room > 1024 { allowance = min(allowance, room) }
        }
        return allowance
    }

    func requestBody(messages: [[String: Any]], model: String, purpose: LLMPurpose, inputCharacters: Int, contextWindow: Int?) -> [String: Any] {
        var opts = options
        if purpose == .vision { opts.thinkingMode = settings.llmVisionThinkingMode }

        var body: [String: Any] = ["model": model, "messages": messages, "stream": false]
        if let v = opts.temperature { body["temperature"] = v }
        if let v = opts.topP { body["top_p"] = v }
        if let v = opts.topK { body["top_k"] = v }
        if let v = opts.minP { body["min_p"] = v }
        if let v = opts.presencePenalty { body["presence_penalty"] = v }
        if let v = opts.repetitionPenalty { body["repetition_penalty"] = v }
        if let v = opts.seed { body["seed"] = v }
        body["max_tokens"] = opts.maxOutputTokens ?? (opts.usesServerMaxTokens ? nil : Self.automaticMaxTokens(inputCharacters: inputCharacters, options: opts, contextWindow: contextWindow))

        var templateKwargs: [String: Any] = [:]
        switch opts.thinkingMode {
        case .modelDefault:
            break
        case .on, .off:
            templateKwargs["enable_thinking"] = (opts.thinkingMode == .on)
        }
        if let preserve = opts.preserveThinking {
            templateKwargs["preserve_thinking"] = preserve
        }
        if opts.thinkingMode != .off {
            if effectiveProvider == .omlx, let budget = opts.effectiveThinkingBudget {
                body["thinking_budget"] = budget
            }
            let effort = opts.reasoningEffort.trimmingCharacters(in: .whitespaces)
            if !effort.isEmpty {
                body["reasoning_effort"] = effort
            }
        }
        // Optional GPU wattage ceiling for oMLX, strictly scoped to Saver mode.
        // oMLX enforces this natively per request and restores full power afterward.
        if effectiveProvider == .omlx,
           PowerProfile.current == .saver,
           settings.saverOMLXPowerLimitWatts >= 5 {
            body["gpu_power_limit_w"] = min(1000, settings.saverOMLXPowerLimitWatts)
        }
        // Apply custom chat_template_kwargs and top-level parameters last so
        // users can override or add keys for any future model family.
        for kwarg in opts.customChatKwargs where kwarg.isEnabled {
            let cleanKey = kwarg.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanKey.isEmpty, let value = kwarg.parsedJSONValue() else { continue }
            switch kwarg.placement {
            case .chatTemplateKwargs:
                templateKwargs[cleanKey] = value
            case .topLevelBody:
                body[cleanKey] = value
            }
        }
        if !templateKwargs.isEmpty {
            body["chat_template_kwargs"] = templateKwargs
        }
        return body
    }

    // MARK: Calling

    func complete(system: String?, user: Any, purpose: LLMPurpose, inputCharacters: Int, contextWindow: Int?, model: String? = nil, timeout: Double? = nil, session: URLSession = .shared) async throws -> LLMCompletion {
        guard let url = endpoint("chat/completions") else { throw SummarizerError.badResponse("Ungültige Basis-URL") }
        var messages: [[String: Any]] = []
        if let system { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": user])

        var request = URLRequest(url: url, timeoutInterval: max(5, timeout ?? settings.llmRequestTimeoutSeconds))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(&request)
        let body = requestBody(messages: messages, model: model ?? settings.activeLLMModel, purpose: purpose, inputCharacters: inputCharacters, contextWindow: contextWindow)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.send(request, body: body, session: session)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SummarizerError.endpointUnreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw SummarizerError.badResponse("HTTP \(statusCode): \(bodyText.prefix(300))")
        }
        return try Self.parseCompletion(data, duration: Date().timeIntervalSince(started))
    }

    /// Everything else in the body is a wish the server may not know.
    private static let requiredKeys: Set<String> = ["model", "messages", "stream"]

    /// Servers change over time. If one rejects the request as invalid, it is
    /// sent once more with only the required fields; if that fails too, the
    /// first answer stands.
    private static func send(_ request: URLRequest, body: [String: Any], session: URLSession) async throws -> (Data, URLResponse) {
        let first = try await session.data(for: request)
        let required = body.filter { requiredKeys.contains($0.key) }
        guard let status = (first.1 as? HTTPURLResponse)?.statusCode, status == 400 || status == 422, required.count < body.count else { return first }
        var retry = request
        retry.httpBody = try JSONSerialization.data(withJSONObject: required)
        let second = try await session.data(for: retry)
        guard let http = second.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return first }
        return second
    }

    static func parseCompletion(_ data: Data, duration: Double) throws -> LLMCompletion {
        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
                let finish_reason: String?
            }
            struct Usage: Decodable {
                struct Details: Decodable { let reasoning_tokens: Int? }
                let prompt_tokens: Int?
                let completion_tokens: Int?
                let completion_tokens_details: Details?
            }
            let choices: [Choice]
            let usage: Usage?
        }
        let decoded: ChatResponse
        do {
            decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        } catch {
            throw SummarizerError.badResponse("Antwort nicht lesbar: \(error.localizedDescription)")
        }
        guard let choice = decoded.choices.first else { throw SummarizerError.emptyCompletion }
        let content = stripReasoning(choice.message.content ?? "")
        guard !content.isEmpty else { throw SummarizerError.emptyCompletion }
        return LLMCompletion(
            content: content,
            finishReason: choice.finish_reason,
            promptTokens: decoded.usage?.prompt_tokens,
            completionTokens: decoded.usage?.completion_tokens,
            reasoningTokens: decoded.usage?.completion_tokens_details?.reasoning_tokens,
            durationSeconds: duration
        )
    }

    /// Servers normally move reasoning into `reasoning_content`, but a model
    /// without a configured reasoning parser emits it inline. Removes
    /// complete `<think>…</think>` blocks, an unterminated leading block
    /// (truncated reasoning), and everything before a stray `</think>`
    /// (template opened the tag in the prompt).
    static func stripReasoning(_ text: String) -> String {
        var result = text
        if let regex = try? NSRegularExpression(pattern: #"<think>[\s\S]*?</think>"#) {
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "")
        }
        if let closing = result.range(of: "</think>") {
            result = String(result[closing.upperBound...])
        }
        if let opening = result.range(of: "<think>") {
            result = String(result[..<opening.lowerBound])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Helpers

    private func endpoint(_ path: String) -> URL? {
        URL(string: effectiveBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + path)
    }

    private func applyAuth(_ request: inout URLRequest) {
        if !effectiveAPIKey.isEmpty {
            request.setValue("Bearer \(effectiveAPIKey)", forHTTPHeaderField: "Authorization")
        }
    }
}


/// Where the local oMLX server keeps its configuration, and which address
/// it listens on. oMLX's server reads `<base>/settings.json`; the base path
/// comes from the menubar app's bootstrap file or `config.json`, defaulting
/// to `~/.omlx`. Reading the port from there means the app follows a port
/// change in oMLX (e.g. 8072) instead of assuming 8000.
enum OMLXLocalConfig {
    static var basePath: URL {
        let home = NSHomeDirectory()
        let support = home + "/Library/Application Support/oMLX"
        if let raw = try? String(contentsOfFile: support + "/base-path", encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return URL(fileURLWithPath: trimmed) }
        }
        if let data = FileManager.default.contents(atPath: support + "/config.json"),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let base = json["base_path"] as? String, !base.isEmpty {
            return URL(fileURLWithPath: base)
        }
        return URL(fileURLWithPath: home + "/.omlx")
    }

    /// `http://<host>:<port>/v1` from oMLX's settings.json, nil if unreadable.
    static func serverBaseURL(settingsFile: URL = basePath.appendingPathComponent("settings.json")) -> String? {
        guard let data = FileManager.default.contents(atPath: settingsFile.path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let server = json["server"] as? [String: Any],
              let port = (server["port"] as? NSNumber)?.intValue else { return nil }
        var host = (server["host"] as? String) ?? "127.0.0.1"
        if host == "0.0.0.0" || host.isEmpty { host = "127.0.0.1" }
        return "http://\(host):\(port)/v1"
    }

    /// API key configured in oMLX's auth settings, nil if empty or missing.
    static func serverAPIKey(settingsFile: URL = basePath.appendingPathComponent("settings.json")) -> String? {
        guard let data = FileManager.default.contents(atPath: settingsFile.path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let auth = json["auth"] as? [String: Any],
              let key = auth["api_key"] as? String, !key.isEmpty else { return nil }
        return key
    }
}
