import SwiftUI

/// Client mirror of the server's AUTH_PASSWORD_VALIDATORS
/// (accounts/password_validators.py). The server stays the real gate —
/// this only saves the user a round-trip and shows what is still missing.
enum PasswordRules {
    static let minLength = 8
    static let longEnough = 12

    private static let sequences = [
        "abcdefghijklmnopqrstuvwxyz", "0123456789", "qwertyuiop", "asdfghjkl",
        "zxcvbnm", "йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю",
    ]

    struct Check: Identifiable {
        let id: String
        let title: String
        let passed: Bool
    }

    static func checks(_ password: String) -> [Check] {
        let long = password.count >= longEnough
        let hasLetter = password.contains { $0.isLetter }
        let hasDigit = password.contains { $0.isNumber }
        let hasClass = password.contains { $0.isUppercase || (!$0.isLetter && !$0.isNumber) }
        return [
            Check(id: "length",
                  title: t("password.rule.length", "От 8 символов"),
                  passed: password.count >= minLength),
            Check(id: "mix",
                  title: t("password.rule.mix", "Буква и цифра"),
                  passed: hasLetter && (hasDigit || long)),
            Check(id: "class",
                  title: t("password.rule.class", "Заглавная буква или символ"),
                  passed: hasClass || long),
            Check(id: "predictable",
                  title: t("password.rule.predictable", "Без «12345», «qwerty» и повторов"),
                  passed: !hasRun(password) && distinctCount(password) >= 4 && !hasRepeat(password)),
        ]
    }

    static func isValid(_ password: String) -> Bool {
        !password.isEmpty && checks(password).allSatisfy(\.passed)
    }

    private static func hasRun(_ password: String) -> Bool {
        let low = password.lowercased()
        for seq in sequences {
            for base in [seq, String(seq.reversed())] {
                let chars = Array(base)
                guard chars.count >= 5 else { continue }
                for i in 0...(chars.count - 5) where low.contains(String(chars[i..<(i + 5)])) {
                    return true
                }
            }
        }
        return false
    }

    private static func distinctCount(_ password: String) -> Int {
        Set(password.lowercased()).count
    }

    private static func hasRepeat(_ password: String) -> Bool {
        var run = 1
        var previous: Character?
        for c in password {
            run = (c == previous) ? run + 1 : 1
            if run >= 4 { return true }
            previous = c
        }
        return false
    }
}

/// Live checklist + strength bar shown under a new-password field.
struct PasswordRulesView: View {
    let password: String

    private var checks: [PasswordRules.Check] { PasswordRules.checks(password) }
    private var passed: Int { password.isEmpty ? 0 : checks.filter(\.passed).count }

    private var barColor: Color {
        passed >= 4 ? .green : (passed >= 3 ? .orange : AuthPalette.coral)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(barColor)
                        .frame(width: geo.size.width * CGFloat(passed) / 4)
                }
            }
            .frame(height: 5)

            ForEach(checks) { check in
                let ok = check.passed && !password.isEmpty
                HStack(spacing: 7) {
                    ZStack {
                        Circle()
                            .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1.4)
                            .background(Circle().fill(ok ? Color.green : .clear))
                        Image(systemName: "checkmark")
                            .font(.system(size: 7, weight: .black))
                            .foregroundStyle(.white)
                            .opacity(ok ? 1 : 0)
                            .scaleEffect(ok ? 1 : 0.5)
                    }
                    .frame(width: 15, height: 15)
                    Text(check.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(ok ? Color.green : AuthPalette.warm)
                }
            }

            Text(t("password.rule.passphrase", "Длинная фраза от 12 символов подойдёт без цифр и заглавных."))
                .font(.system(size: 11))
                .foregroundStyle(AuthPalette.warm)
                .padding(.top, 1)
        }
        .animation(.easeOut(duration: 0.18), value: passed)
    }
}
