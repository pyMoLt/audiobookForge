import Foundation
import XCTest
@testable import AudiobookForge

final class LLMSettingsTests: XCTestCase {
    func testExistingSettingsDecodeAndKeepLMStudioValues() throws {
        let data = Data(#"{"llmBaseURL":"http://localhost:1234/v1","llmModel":"existing-model","llmProvider":"lmStudio"}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(settings.llmProvider, .lmStudio)
        XCTAssertEqual(settings.activeLLMBaseURL, "http://localhost:1234/v1")
        XCTAssertEqual(settings.activeLLMModel, "existing-model")
    }

    func testFreshSettingsDefaultToOMLX() {
        XCTAssertEqual(AppSettings().llmProvider, .omlx)
        XCTAssertEqual(AppSettings().activeLLMBaseURL, LLMProviderID.omlx.defaultBaseURL)
    }

    /// Values saved by the intermediate (always-sent) sampling design must
    /// not turn into overrides — otherwise they'd keep masking the model preset.
    func testLegacySamplingKeysAreIgnored() throws {
        let data = Data(#"{"llmTemperature":0.9,"llmTopP":1.0,"llmTopK":40,"llmProvider":"omlx","omlxModel":"m"}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertNil(settings.omlxGeneration.temperature, "legacy 0.9 ignored, server preset applies")
        XCTAssertNil(settings.omlxGeneration.topP)
        XCTAssertNil(settings.omlxGeneration.topK)
        XCTAssertEqual(settings.activeLLMModel, "m")
    }

    func testUnsetOptionsAreNotSentSoServerPresetApplies() {
        var settings = AppSettings()
        settings.omlxModel = "any-future-model"
        let body = LLMClient(settings: settings).requestBody(messages: [], model: "any-future-model", purpose: .summary, inputCharacters: 30_000, contextWindow: nil)
        for key in ["temperature", "top_p", "top_k", "min_p", "presence_penalty", "repetition_penalty", "seed"] {
            XCTAssertNil(body[key], "\(key) should not be sent when not overridden")
        }
        // Default: the server decides about thinking, no budget either.
        XCTAssertNil(body["chat_template_kwargs"])
        XCTAssertNil(body["thinking_budget"])
        XCTAssertNil(body["reasoning_effort"])
        // Automatic output allowance: 30k chars ≈ 10k tokens → 125% = 12 500
        // (60 % cut off a third of EN→DE answers, measured on oMLX), plus
        // room for a model that thinks on its own.
        XCTAssertEqual(body["max_tokens"] as? Int, 12_500 + 16_384)

        settings.omlxGeneration.thinkingMode = .off
        let quick = LLMClient(settings: settings).requestBody(messages: [], model: "any-future-model", purpose: .summary, inputCharacters: 30_000, contextWindow: nil)
        XCTAssertEqual((quick["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"], false)
        XCTAssertEqual(quick["max_tokens"] as? Int, 12_500)
    }

    func testOverridesAndThinkingAreSent() {
        var settings = AppSettings()
        settings.omlxGeneration.temperature = 0.35
        settings.omlxGeneration.topK = 20
        settings.omlxGeneration.presencePenalty = 0
        settings.omlxGeneration.thinkingMode = .on
        settings.omlxGeneration.thinkingBudgetTokens = 200 // clamped to minimum
        settings.omlxGeneration.reasoningEffort = "low"
        let body = LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 3_000, contextWindow: nil)
        XCTAssertEqual(body["temperature"] as? Double, 0.35)
        XCTAssertEqual(body["top_k"] as? Int, 20)
        XCTAssertEqual(body["presence_penalty"] as? Double, 0)
        XCTAssertEqual((body["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"], true)
        XCTAssertEqual(body["thinking_budget"] as? Int, LLMGenerationOptions.minimumThinkingBudget)
        XCTAssertEqual(body["reasoning_effort"] as? String, "low")
        XCTAssertEqual(body["max_tokens"] as? Int, 2048 + LLMGenerationOptions.minimumThinkingBudget)
    }

    func testModelDefaultThinkingSendsNoSwitch() {
        var settings = AppSettings()
        settings.omlxGeneration.thinkingMode = .modelDefault
        settings.omlxGeneration.thinkingBudgetTokens = 4096 // only applies when thinking is on
        let body = LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 3_000, contextWindow: nil)
        XCTAssertNil(body["chat_template_kwargs"])
        XCTAssertNil(body["thinking_budget"])
    }

    /// With everything left to the server, the request carries only what a chat request needs.
    func testServerDefaultsSendOnlyRequiredFields() throws {
        for provider in [LLMProviderID.omlx, .lmStudio, .custom] {
            var settings = AppSettings()
            settings.llmProvider = provider
            settings.activeGenerationOptions.usesServerMaxTokens = true
            let client = LLMClient(settings: settings, serverPreset: nil)
            let body = client.requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 30_000, contextWindow: 32_768)
            XCTAssertEqual(Set(body.keys), ["model", "messages", "stream"], provider.rawValue)

            let copy = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
            XCTAssertTrue(copy.activeGenerationOptions.usesServerMaxTokens)
            settings.activeGenerationOptions.maxOutputTokens = 900
            let limited = LLMClient(settings: settings, serverPreset: nil).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 30_000, contextWindow: nil)
            XCTAssertEqual(limited["max_tokens"] as? Int, 900, "own value wins")
        }
    }

    /// Values saved by earlier versions stay as they are.
    func testSavedOverridesSurviveNewDefaults() throws {
        let data = Data(#"{"llmProvider":"omlx","omlxGeneration":{"temperature":0.4,"thinkingMode":"off","thinkingBudgetTokens":4096,"reasoningEffort":""}}"#.utf8)
        let options = try JSONDecoder().decode(AppSettings.self, from: data).omlxGeneration
        XCTAssertEqual(options.temperature, 0.4)
        XCTAssertEqual(options.thinkingMode, .off)
        XCTAssertFalse(options.usesServerMaxTokens)
    }

    // MARK: Servers that reject a parameter

    private func complete(rejecting keys: Set<String>) async throws -> LLMCompletion {
        PickyServer.reset(rejecting: keys)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PickyServer.self]
        var settings = AppSettings()
        settings.omlxBaseURL = "http://picky.test/v1"
        settings.omlxGeneration.topK = 20
        return try await LLMClient(settings: settings, serverPreset: nil)
            .complete(system: "s", user: "u", purpose: .summary, inputCharacters: 100, contextWindow: nil, model: "m", session: URLSession(configuration: configuration))
    }

    func testRejectedParametersAreDroppedOnce() async throws {
        let answer = try await complete(rejecting: ["top_k"])
        XCTAssertEqual(answer.content, "ok")
        XCTAssertEqual(PickyServer.requests.count, 2)
        XCTAssertEqual(PickyServer.requests.last, ["model", "messages", "stream"])

        _ = try await complete(rejecting: [])
        XCTAssertEqual(PickyServer.requests.count, 1, "accepted requests are sent once")
        XCTAssertTrue(PickyServer.requests[0].contains("top_k"), "own values still reach the server")
    }

    func testInvalidRequestIsReportedAfterOneRetry() async {
        do {
            _ = try await complete(rejecting: ["messages"])
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue("\(error)".contains("422"), "\(error)")
        }
        XCTAssertEqual(PickyServer.requests.count, 2)
    }

    func testVisionUsesItsOwnThinkingMode() {
        var settings = AppSettings()
        settings.omlxGeneration.thinkingMode = .on
        settings.llmVisionThinkingMode = .off
        let body = LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .vision, inputCharacters: 100, contextWindow: nil)
        XCTAssertEqual((body["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"], false)
    }

    func testThinkingBudgetIsOMLXOnly() {
        var settings = AppSettings()
        settings.llmProvider = .lmStudio
        settings.lmStudioGeneration.thinkingMode = .on
        let body = LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 100, contextWindow: nil)
        XCTAssertNil(body["thinking_budget"])
        XCTAssertNotNil(body["chat_template_kwargs"])
    }

    func testAutomaticMaxTokensRespectsContextWindow() {
        var options = LLMGenerationOptions()
        options.thinkingMode = .off
        let tokens = LLMClient.automaticMaxTokens(inputCharacters: 60_000, options: options, contextWindow: 24_000)
        // input ≈ 20 000 tokens; room = 24 000 - 20 000 - 1024 = 2976
        XCTAssertEqual(tokens, 2976)
    }

    func testContextWindowCapsSummarizationBudget() {
        var settings = AppSettings()
        settings.omlxGeneration.thinkingMode = .off
        settings.paperTuning.summarizationChunkCharacterBudget = 75_000
        XCTAssertEqual(settings.effectiveSummarizationBudget(for: .paper, contextWindow: nil), 75_000)
        XCTAssertEqual(settings.effectiveSummarizationBudget(for: .paper, contextWindow: 262_144), 75_000)
        // 16k window, thinking off: (16384-1536)/2.25 = 6599 tokens → 19 797 chars
        XCTAssertEqual(settings.effectiveSummarizationBudget(for: .paper, contextWindow: 16_384), 19_797)
        settings.llmContextLimitTokens = 16_384
        XCTAssertEqual(settings.effectiveSummarizationBudget(for: .paper, contextWindow: 262_144), 19_797)
        // The server decides about thinking: a quarter of the window stays free, (16384-4096-1536)/2.25 = 4778 tokens
        settings.omlxGeneration.thinkingMode = .modelDefault
        XCTAssertEqual(settings.effectiveSummarizationBudget(for: .paper, contextWindow: 262_144), 14_334)
    }

    func testStripReasoning() {
        XCTAssertEqual(LLMClient.stripReasoning("<think>\nplan\n</think>\n\n## A\nText"), "## A\nText")
        XCTAssertEqual(LLMClient.stripReasoning("leftover reasoning</think>\n## A\nText"), "## A\nText")
        XCTAssertEqual(LLMClient.stripReasoning("## A\nText<think>unterminated"), "## A\nText")
        XCTAssertEqual(LLMClient.stripReasoning("Plain"), "Plain")
    }

    func testParseCompletionReadsUsageAndFinishReason() throws {
        let json = #"{"choices":[{"message":{"content":"Hallo","reasoning_content":"x"},"finish_reason":"length"}],"usage":{"prompt_tokens":10,"completion_tokens":20,"completion_tokens_details":{"reasoning_tokens":5}}}"#
        let completion = try LLMClient.parseCompletion(Data(json.utf8), duration: 2)
        XCTAssertEqual(completion.content, "Hallo")
        XCTAssertTrue(completion.wasTruncated)
        XCTAssertEqual(completion.reasoningTokens, 5)
        XCTAssertEqual(completion.tokensPerSecond, 10)
    }

    func testOMLXPresetParsingReadsBasicFields() throws {
        let json = #"{"version":1,"models":{"Qwen3.6-35B-A3B-UD-MLX-4bit":{"max_context_window":156000,"max_tokens":10000,"temperature":0.7,"top_p":0.95,"top_k":20,"presence_penalty":1.0,"thinking_budget_enabled":false}}}"#
        let preset = try XCTUnwrap(LLMServerPreset.parseOMLXModelSettings(Data(json.utf8), modelID: "qwen3.6-35b-a3b-ud-mlx-4bit"))
        XCTAssertEqual(preset.temperature, 0.7)
        XCTAssertEqual(preset.topP, 0.95)
        XCTAssertEqual(preset.topK, 20)
        XCTAssertEqual(preset.maxContextWindow, 156_000)
    }

    func testPreferredModelMatchesLMStudioIDAndSkipsNonChatModels() {
        let ids = ["OmniVoice-bf16", "Qwen3-Embedding-4B-MLX-8bit", "Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit", "Qwen3.5-2B-bf16", "Qwen3.6-35B-A3B-6bit", "Qwen3.6-35B-A3B-UD-MLX-4bit"]
        XCTAssertEqual(LLMClient.preferredModel(from: ids, hint: "qwen3.6-35b-a3b-ud-mlx"), "Qwen3.6-35B-A3B-UD-MLX-4bit")
        XCTAssertEqual(LLMClient.preferredModel(from: ids, hint: ""), "Qwen3.5-2B-bf16")
        XCTAssertNil(LLMClient.preferredModel(from: ["OmniVoice-bf16"], hint: ""))
    }

    func testServerTopPPresetIsNeverRewrittenWithoutExplicitOverride() {
        var settings = AppSettings()
        settings.omlxModel = "m"
        var preset = LLMServerPreset()
        preset.topP = 95
        // Server decides unless the user explicitly sets an override.
        var body = LLMClient(settings: settings, serverPreset: preset).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 100, contextWindow: nil)
        XCTAssertNil(body["top_p"])

        settings.omlxGeneration.topP = 0.8
        body = LLMClient(settings: settings, serverPreset: preset).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 100, contextWindow: nil)
        XCTAssertEqual(body["top_p"] as? Double, 0.8)
    }

    func testVisionEndpointResolutionAndLegacyMigration() throws {
        var settings = AppSettings()
        settings.llmProvider = .omlx
        settings.omlxModel = "main-llm"
        settings.omlxBaseURL = "http://127.0.0.1:8000/v1"

        // sameAsLLM without override falls back to main model & endpoint.
        XCTAssertEqual(settings.effectiveVisionProvider, .omlx)
        XCTAssertEqual(settings.effectiveVisionBaseURL, "http://127.0.0.1:8000/v1")
        XCTAssertEqual(settings.effectiveVisionModel, "main-llm")

        // Per-provider vision model override in sameAsLLM mode.
        settings.omlxVisionModel = "qwen-vl"
        XCTAssertEqual(settings.effectiveVisionModel, "qwen-vl")
        XCTAssertEqual(LLMClient.forVision(settings: settings).effectiveBaseURL, "http://127.0.0.1:8000/v1")

        // Separate vision endpoint.
        settings.visionEndpointMode = .separate
        settings.visionProvider = .lmStudio
        settings.visionBaseURL = "http://localhost:1234/v1"
        settings.visionModel = "lm-vision-7b"
        XCTAssertEqual(settings.effectiveVisionProvider, .lmStudio)
        XCTAssertEqual(settings.effectiveVisionBaseURL, "http://localhost:1234/v1")
        XCTAssertEqual(settings.effectiveVisionModel, "lm-vision-7b")
        let visionClient = LLMClient.forVision(settings: settings)
        XCTAssertEqual(visionClient.effectiveProvider, .lmStudio)
        XCTAssertEqual(visionClient.effectiveBaseURL, "http://localhost:1234/v1")

        // Legacy settings.json migration: llmVisionModelOverride -> active provider's vision slot
        // and unknown legacy `correctImplausibleServerPresets` key safely ignored.
        let legacyJSON = Data(#"{"llmProvider":"lmStudio","llmVisionModelOverride":"old-vlm","correctImplausibleServerPresets":true}"#.utf8)
        let migrated = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertEqual(migrated.lmStudioVisionModel, "old-vlm")
        XCTAssertEqual(migrated.effectiveVisionModel, "old-vlm")
    }

    func testLMStudioLifecycleSettingsAndCLIResolution() throws {
        let defaults = AppSettings()
        XCTAssertFalse(defaults.autoStartLMStudio)
        XCTAssertFalse(defaults.autoUnloadLMStudioAfterPass)
        XCTAssertFalse(defaults.shouldAutoStart(provider: .lmStudio))
        XCTAssertFalse(defaults.shouldAutoUnload(provider: .lmStudio))

        let jsonWithKeys = Data(#"{"autoStartLMStudio":true,"autoUnloadLMStudioAfterPass":true}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: jsonWithKeys)
        XCTAssertTrue(decoded.autoStartLMStudio)
        XCTAssertTrue(decoded.autoUnloadLMStudioAfterPass)
        XCTAssertTrue(decoded.shouldAutoStart(provider: .lmStudio))
        XCTAssertTrue(decoded.shouldAutoUnload(provider: .lmStudio))
        XCTAssertFalse(decoded.shouldAutoStart(provider: .custom))

        if LMStudioLifecycleManager.isCLIAvailable {
            XCTAssertNotNil(LMStudioLifecycleManager.cliURL)
        } else {
            XCTAssertNil(LMStudioLifecycleManager.cliURL)
        }
    }

    func testOldDefaultPromptIsUpgradedButCustomPromptKept() throws {
        for legacy in PromptTemplates.legacyDefaultSystemPrompts {
            let data = try JSONSerialization.data(withJSONObject: ["promptTemplates": ["systemPrompt": legacy]])
            XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data).promptTemplates.systemPrompt, PromptTemplates.defaultSystemPrompt)
        }
        let custom = try JSONSerialization.data(withJSONObject: ["promptTemplates": ["systemPrompt": "Mein eigener Prompt"]])
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: custom).promptTemplates.systemPrompt, "Mein eigener Prompt")
    }

    func testDefaultPromptAsksForListenerFriendlyOutput() {
        let prompt = PromptTemplates.defaultSystemPrompt
        XCTAssertTrue(prompt.contains("Write all numbers as words"))
        XCTAssertTrue(prompt.contains("Expand abbreviations"))
        XCTAssertTrue(prompt.contains("citation markers"))
        XCTAssertTrue(prompt.contains("\n- Write all numbers"), "list items must stay on their own lines")
    }

    func testOMLXPortIsReadFromItsSettingsFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("omlx-settings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"server":{"host":"127.0.0.1","port":8072},"model":{}}"#.utf8).write(to: file)
        XCTAssertEqual(OMLXLocalConfig.serverBaseURL(settingsFile: file), "http://127.0.0.1:8072/v1")
        try Data(#"{"server":{"host":"0.0.0.0","port":9000}}"#.utf8).write(to: file)
        XCTAssertEqual(OMLXLocalConfig.serverBaseURL(settingsFile: file), "http://127.0.0.1:9000/v1")
        XCTAssertNil(OMLXLocalConfig.serverBaseURL(settingsFile: file.appendingPathExtension("missing")))
    }

    func testOMLXLifecycleSettingsDefaultsAndDecoding() throws {
        let defaults = AppSettings()
        XCTAssertFalse(defaults.autoStartOMLX, "autoStartOMLX must default to false")
        XCTAssertFalse(defaults.autoUnloadOMLXAfterPass, "autoUnloadOMLXAfterPass must default to false")

        let jsonWithoutKeys = Data(#"{"llmProvider":"omlx"}"#.utf8)
        let decoded1 = try JSONDecoder().decode(AppSettings.self, from: jsonWithoutKeys)
        XCTAssertFalse(decoded1.autoStartOMLX)
        XCTAssertFalse(decoded1.autoUnloadOMLXAfterPass)

        let jsonWithKeys = Data(#"{"autoStartOMLX":true,"autoUnloadOMLXAfterPass":true}"#.utf8)
        let decoded2 = try JSONDecoder().decode(AppSettings.self, from: jsonWithKeys)
        XCTAssertTrue(decoded2.autoStartOMLX)
        XCTAssertTrue(decoded2.autoUnloadOMLXAfterPass)
    }

    func testOMLXCLIResolution() {
        // If oMLX is installed on the machine, cliURL should find it; otherwise nil
        let isCLI = OMLXLifecycleManager.isCLIAvailable
        if isCLI {
            XCTAssertNotNil(OMLXLifecycleManager.cliURL)
        } else {
            XCTAssertNil(OMLXLifecycleManager.cliURL)
        }
    }
}

/// Answers "ok" unless the request carries one of the rejected fields.
private final class PickyServer: URLProtocol {
    nonisolated(unsafe) static var requests: [Set<String>] = []
    nonisolated(unsafe) private static var rejected: Set<String> = []

    static func reset(rejecting keys: Set<String>) { requests = []; rejected = keys }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(buffer, count: count)
            }
        }
        let keys = Set(((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]).keys)
        Self.requests.append(keys)
        let isRejected = !keys.isDisjoint(with: Self.rejected)
        let body = isRejected ? #"{"detail":"unknown field"}"# : #"{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}]}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: isRejected ? 422 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
