import XCTest
@testable import CLIProxyMenuBar

final class OpenAICompatibilityConfigTests: XCTestCase {
    private func example(_ keys: [String]) -> OpenAICompatibilityConfig.Entry {
        OpenAICompatibilityConfig.Entry(
            comment: "Example provider",
            name: "example",
            baseURL: "https://example.invalid/v1",
            apiKeys: keys,
            models: ["example-model", "example-model-contributor", "example-full", "example-full-contributor"]
        )
    }

    private func mistral(_ keys: [String]) -> OpenAICompatibilityConfig.Entry {
        OpenAICompatibilityConfig.Entry(
            comment: "Mistral", name: "mistral", baseURL: "https://api.mistral.ai/v1",
            apiKeys: keys, models: ["mistral-large-4"]
        )
    }

    func testRendersOneProviderWithMultipleKeysAndModels() {
        let expected = """

        # Example provider (auto-added by DroidProxy)
        openai-compatibility:
          - name: "example"
            base-url: "https://example.invalid/v1"
            api-key-entries:
              - api-key: "k1"
              - api-key: "k2"
            models:
              - name: "example-model"
              - name: "example-model-contributor"
              - name: "example-full"
              - name: "example-full-contributor"

        """
        XCTAssertEqual(OpenAICompatibilityConfig.render([example(["k1", "k2"])]), expected)
    }

    func testProvidersShareOneTopLevelKey() {
        let config = OpenAICompatibilityConfig.render([example(["m"]), mistral(["a", "b"])])
        XCTAssertEqual(config.components(separatedBy: "openai-compatibility:").count - 1, 1)
        XCTAssertEqual(config.components(separatedBy: "\n  - name:").count - 1, 2)
        XCTAssertTrue(config.contains("# Example provider (auto-added by DroidProxy)"))
        XCTAssertTrue(config.contains("# Mistral (auto-added by DroidProxy)"))
        XCTAssertTrue(config.contains("  - name: \"mistral\"\n    base-url: \"https://api.mistral.ai/v1\""))
        XCTAssertEqual(config.components(separatedBy: "- api-key:").count - 1, 3)
    }

    func testProviderWithoutKeysIsOmitted() {
        let config = OpenAICompatibilityConfig.render([example([]), mistral(["a"])])
        XCTAssertFalse(config.contains("example"))
        XCTAssertTrue(config.contains("\"mistral\""))
    }

    func testQuotesBackslashesAndNewlinesAreEscaped() {
        let config = OpenAICompatibilityConfig.render([mistral(["quote\"\\\nkey"])])
        XCTAssertTrue(config.contains("- api-key: \"quote\\\"\\\\\\nkey\""))
        XCTAssertEqual(config.components(separatedBy: "\n").count, OpenAICompatibilityConfig.render([mistral(["quotekey"])]).components(separatedBy: "\n").count)
    }

    func testNoEntriesOrNoKeysRenderNothing() {
        XCTAssertEqual(OpenAICompatibilityConfig.render([]), "")
        XCTAssertEqual(OpenAICompatibilityConfig.render([example([]), mistral([])]), "")
    }
}
