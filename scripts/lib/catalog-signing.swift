// Ed25519 signing of the runtime catalog, run by scripts/sign-catalog.sh with `swift` (CryptoKit ships with macOS, so
// nothing is installed). The private key is a raw 32-byte seed in base64; it is read from the environment
// (GLUON_CATALOG_SIGNING_KEY), never from the command line, where other processes could see it.
//
// Usage: swift catalog-signing.swift keygen <seed file>
//        swift catalog-signing.swift sign <file>
//        swift catalog-signing.swift verify <file> <signature file> <base64 public key>
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("sign-catalog.sh: \(message)\n".utf8))
    exit(1)
}

func signingKey() -> Curve25519.Signing.PrivateKey {
    guard let text = ProcessInfo.processInfo.environment["GLUON_CATALOG_SIGNING_KEY"],
          let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), seed.count == 32,
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
        fail("GLUON_CATALOG_SIGNING_KEY is not the base64 of a 32-byte Ed25519 seed")
    }
    return key
}

func read(_ path: String) -> Data {
    guard let data = FileManager.default.contents(atPath: path) else { fail("cannot read \(path)") }
    return data
}

/// Creates the seed file readable by its owner only, refusing to replace an existing one.
func keygen(_ path: String) {
    let key = Curve25519.Signing.PrivateKey()
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard descriptor >= 0 else { fail("cannot create \(path) (it must not exist yet)") }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    handle.write(Data((key.rawRepresentation.base64EncodedString() + "\n").utf8))
    print(key.publicKey.rawRepresentation.base64EncodedString())
}

func sign(_ path: String) {
    guard let signature = try? signingKey().signature(for: read(path)) else { fail("could not sign \(path)") }
    print(signature.base64EncodedString())
}

func verify(_ path: String, _ signaturePath: String, _ publicKey: String) {
    guard let raw = Data(base64Encoded: publicKey),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
        fail("the public key is not the base64 of a 32-byte Ed25519 key")
    }
    let text = String(decoding: read(signaturePath), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let signature = Data(base64Encoded: text), key.isValidSignature(signature, for: read(path)) else {
        fail("the signature of \(path) does not match")
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("keygen", 2): keygen(arguments[1])
case ("sign", 2): sign(arguments[1])
case ("verify", 4): verify(arguments[1], arguments[2], arguments[3])
default: fail("usage: keygen <seed file> | sign <file> | verify <file> <signature file> <base64 public key>")
}
