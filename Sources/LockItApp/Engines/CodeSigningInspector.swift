import Foundation
import Security

enum CodeSigningInspector {
    struct SigningStatus: Sendable, Equatable {
        let isPersistent: Bool
        let isAdHoc: Bool
        let identityName: String?
        let summary: String
    }

    static func inspectSelf() -> SigningStatus {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess,
              let selfCode else {
            return SigningStatus(
                isPersistent: false,
                isAdHoc: false,
                identityName: nil,
                summary: "Unsigned binary — Accessibility resets on rebuild"
            )
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode else {
            return SigningStatus(
                isPersistent: false,
                isAdHoc: false,
                identityName: nil,
                summary: "Could not inspect code signature"
            )
        }

        var cfInfo: CFDictionary?
        let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, infoFlags, &cfInfo) == errSecSuccess,
              let info = cfInfo as? [String: Any] else {
            return SigningStatus(
                isPersistent: false,
                isAdHoc: false,
                identityName: nil,
                summary: "Unsigned binary — Accessibility resets on rebuild"
            )
        }

        let rawFlags = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let isAdHoc = (rawFlags & SecCodeSignatureFlags.adhoc.rawValue) != 0

        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let leaf = certs.first,
           !isAdHoc {
            let name = (SecCertificateCopySubjectSummary(leaf) as String?) ?? "Certificate"
            return SigningStatus(
                isPersistent: true,
                isAdHoc: false,
                identityName: name,
                summary: "Persistent Cert (\(name)) — Accessibility survives rebuilds"
            )
        }

        if isAdHoc {
            return SigningStatus(
                isPersistent: false,
                isAdHoc: true,
                identityName: nil,
                summary: "Ad-hoc signed — run ./Scripts/setup-dev-cert.sh to persist Accessibility"
            )
        }

        return SigningStatus(
            isPersistent: false,
            isAdHoc: false,
            identityName: nil,
            summary: "Unsigned binary — Accessibility resets on rebuild"
        )
    }
}
