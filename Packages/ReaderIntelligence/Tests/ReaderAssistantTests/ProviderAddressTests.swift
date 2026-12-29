import Foundation
import Testing
@testable import ReaderAssistant

@Suite struct ProviderAddressTests {
    @Test(arguments: [
        ("localhost:11434", "http://localhost:11434/v1"),
        ("192.168.1.20:11434/", "http://192.168.1.20:11434/v1"),
        ("http://my-mac.local:11434/v1", "http://my-mac.local:11434/v1"),
        ("api.example.com", "https://api.example.com/v1"),
        (" HTTPS://API.Example.com/openai/v2/ ", "https://api.example.com/openai/v2"),
        ("http://[fe80::1]:8080", "http://[fe80::1]:8080/v1"),
    ])
    func readsAddressesAsTyped(text: String, expected: String) throws {
        #expect(try ProviderAddress.url(from: text, format: .openAI).absoluteString == expected)
    }

    @Test(arguments: [
        "http://api.example.com", "http://8.8.8.8", "http://172.32.0.1", "http://192.169.0.1", "http://localhost.evil.com",
        "http://10.0.0.1.evil.com", "http://0x7f000001", "http://[2001:4860::8888]", "http://192.168.1.20.",
    ])
    func refusesPlainHTTPOutsideTheLocalNetwork(text: String) {
        #expect(throws: ProviderAddress.Problem.self) { try ProviderAddress.url(from: text, format: .openAI) }
    }

    @Test(arguments: ["", "   ", "ftp://example.com", "https://", "https://user:pass@example.com", "https://example.com?a=b", "file:///etc"])
    func refusesWhatIsNotAnAddress(text: String) {
        #expect(throws: ProviderAddress.Problem.self) { try ProviderAddress.url(from: text, format: .openAI) }
    }

    @Test(arguments: ["127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "169.254.1.1", "::1", "[::1]", "fd00::1", "fe80::1%en0"])
    func knowsLocalHosts(host: String) { #expect(ProviderAddress.isLocal(host)) }

    @Test func aNewAddressNeedsNewApproval() {
        var provider = ModelProvider.test(.openAI)
        #expect(!provider.isApproved)
        provider.approvedAddress = provider.address
        #expect(provider.isApproved)
        provider.address = URL(string: "https://other.example.com/v1")!
        #expect(!provider.isApproved)
    }

    @Test func assumesAContextWhenNobodySays() {
        func context(_ address: String, reported: Int? = nil, own: Int? = nil) -> Int {
            ModelProvider(
                name: "Test", format: .openAI, address: URL(string: address)!, models: [ModelInfo(id: "m", contextTokens: reported)],
                contextTokens: own
            ).contextTokens(of: "m")
        }
        #expect(context("http://localhost:11434/v1") == 4096)
        #expect(context("https://api.openai.com/v1") == 128_000)
        #expect(context("https://api.example.com/v1") == 32_000)
        #expect(context("https://api.openai.com/v1", reported: 16_000) == 16_000)
        #expect(context("https://api.openai.com/v1", reported: 16_000, own: 8000) == 8000)
    }

    @Test func presetsAreValid() throws {
        for preset in ProviderPreset.all {
            #expect(try ProviderAddress.url(from: preset.address, format: preset.format).absoluteString == preset.address)
        }
    }
}
