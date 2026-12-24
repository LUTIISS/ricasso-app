import Foundation
import RicassoCore
import Security

/// Who has signed an app.
///
/// Ricasso has no paid certificate from Apple, so nobody but Ricasso itself can tell whether an archive is its own. The rule is
/// the one macOS ties the permissions to: the same identifier, signed with the same certificate. Whoever gets into the
/// repository with the releases still cannot make an app that passes it.
enum Signature {
    /// `nil` for a build without the certificate. It could not tell its own successor from a stranger's.
    static var ownRule: SecRequirement? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var file: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file else { return nil }
        return rule(of: file)
    }

    static func rule(ofAppAt url: URL) -> SecRequirement? {
        var file: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &file) == errSecSuccess, let file else { return nil }
        return rule(of: file)
    }

    private static func rule(of code: SecStaticCode) -> SecRequirement? {
        var rule: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &rule) == errSecSuccess, let rule else { return nil }
        var text: CFString?
        guard SecRequirementCopyString(rule, [], &text) == errSecSuccess, (text as String?)?.contains("certificate leaf") == true else { return nil }
        return rule
    }

    /// Every file of the app is looked at, and nothing may have been added or changed.
    static func holds(_ rule: SecRequirement, forAppAt url: URL) -> Bool {
        var file: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &file) == errSecSuccess, let file else { return false }
        let strict = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(file, strict, rule) == errSecSuccess
    }
}
