import Foundation

/// Files that usually hold passwords, keys or tokens. A model cannot look them up, and a person who asks about one is
/// warned first.
public enum SecretFiles {
    private static let names: Set<String> = [
        ".netrc", "_netrc", ".npmrc", ".pypirc", ".pgpass", ".htpasswd", ".git-credentials", ".dockercfg", "credentials",
        "credentials.json", "secrets.json", "local.settings.json", "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "master.key",
        "service-account.json", "terraform.tfvars",
    ]
    private static let extensions: Set<String> = [
        "env", "pem", "key", "p8", "p12", "pfx", "jks", "keystore", "kdbx", "mobileprovision", "tfstate", "ppk",
    ]
    private static let examples: Set<String> = ["example", "sample", "template", "dist", "defaults"]

    public static func contains(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let pieces = name.split(separator: ".").map(String.init)
        if let last = pieces.last, examples.contains(last) { return false }
        if names.contains(name) || (name.contains(".") && extensions.contains(pieces.last ?? "")) { return true }
        // `.env.local`, `.env.production`, `secrets.yaml`, `secrets.dev.yaml`
        return name.hasPrefix(".env.") || name == ".envrc" || (pieces.count > 1 && ["secrets", "secret"].contains(pieces[0]))
    }
}
