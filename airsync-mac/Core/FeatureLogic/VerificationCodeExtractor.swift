//
//  VerificationCodeExtractor.swift
//  airsync-mac
//
//  Finds a one-time verification code (OTP, 2FA) in notification text. Idea from upstream
//  pull request #303; rewritten to pick the number next to the keyword, so amounts, dates and
//  order numbers in the same message are not copied instead of the code.
//

import Foundation

enum VerificationCodeExtractor {
    /// Words that mark a message as carrying a code. Without one, nothing is extracted, which
    /// keeps prices, counts and years out.
    static let keywords = [
        "otp", "code", "passcode", "pin", "verification", "verify", "authentication",
        "authenticate", "2fa", "two-factor", "two factor", "one-time", "one time",
        "login", "log in", "sign-in", "sign in", "security", "confirm", "activation", "validate",
    ]

    /// Words that, right before a number, mean it is money rather than a code.
    private static let amountMarkers = ["rs", "rs.", "inr", "₹", "$", "usd", "eur", "€", "£", "amt", "amount"]

    private struct Candidate {
        let code: String
        let range: Range<String.Index>
    }

    /// Returns the digits of the most likely code, or nil.
    static func extract(title: String, body: String) -> String? {
        let text = "\(title)\n\(body)"
        let lowered = text.lowercased()
        let keywordRanges = keywords.flatMap { ranges(of: $0, in: lowered) }
        guard !keywordRanges.isEmpty else { return nil }

        let candidates = findCandidates(in: text).filter { !isAmount($0, in: lowered) && !isYear($0.code) }
        guard !candidates.isEmpty else { return nil }

        // The code is the number closest to a keyword; among equally close ones, prefer
        // 6 digits (the most common length), then the earlier one.
        func distance(_ candidate: Candidate) -> Int {
            keywordRanges.map { keyword in
                if keyword.upperBound <= candidate.range.lowerBound {
                    return lowered.distance(from: keyword.upperBound, to: candidate.range.lowerBound)
                }
                if candidate.range.upperBound <= keyword.lowerBound {
                    return lowered.distance(from: candidate.range.upperBound, to: keyword.lowerBound)
                }
                return 0
            }.min() ?? Int.max
        }
        return candidates.min { lhs, rhs in
            let dl = distance(lhs), dr = distance(rhs)
            if dl != dr { return dl < dr }
            let sl = lhs.code.count == 6, sr = rhs.code.count == 6
            if sl != sr { return sl }
            return lhs.range.lowerBound < rhs.range.lowerBound
        }?.code
    }

    /// Plain 4 to 8 digit numbers, plus the common grouped forms "123 456", "123-456",
    /// "1234 5678" and "12 34 56". Dates like 20-12-2026 do not match a grouped form.
    private static let patterns = [
        #"(?<![\d.,:/])(\d{3})[ \-](\d{3})(?![\d:/]|[.,]\d)"#,
        #"(?<![\d.,:/])(\d{4}) (\d{4})(?![\d:/]|[.,]\d)"#,
        #"(?<![\d.,:/])(\d{2}) (\d{2}) (\d{2})(?![\d:/]|[.,]\d)"#,
        #"(?<![\d.,:/])(\d{4,8})(?![\d:/]|[.,]\d)"#,
    ]

    private static func findCandidates(in text: String) -> [Candidate] {
        var result: [Candidate] = []
        var taken: [Range<String.Index>] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let whole = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: whole) {
                guard let range = Range(match.range, in: text),
                      !taken.contains(where: { $0.overlaps(range) }) else { continue }
                var digits = ""
                for group in 1..<match.numberOfRanges {
                    if let groupRange = Range(match.range(at: group), in: text) {
                        digits += text[groupRange]
                    }
                }
                guard (4...8).contains(digits.count) else { continue }
                result.append(Candidate(code: digits, range: range))
                taken.append(range)
            }
        }
        return result
    }

    private static func isAmount(_ candidate: Candidate, in lowered: String) -> Bool {
        let prefix = lowered[..<candidate.range.lowerBound]
            .suffix(8)
            .trimmingCharacters(in: .whitespaces)
        return amountMarkers.contains { prefix.hasSuffix($0) }
    }

    private static func isYear(_ code: String) -> Bool {
        guard code.count == 4, let value = Int(code) else { return false }
        return (1900...2099).contains(value)
    }

    private static func ranges(of word: String, in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while let range = text.range(of: word, range: searchStart..<text.endIndex) {
            if isWordBoundary(before: range.lowerBound, in: text), isWordBoundary(after: range.upperBound, in: text) {
                found.append(range)
            }
            searchStart = range.upperBound
        }
        return found
    }

    private static func isWordBoundary(before index: String.Index, in text: String) -> Bool {
        guard index > text.startIndex else { return true }
        return !text[text.index(before: index)].isLetter
    }

    private static func isWordBoundary(after index: String.Index, in text: String) -> Bool {
        guard index < text.endIndex else { return true }
        return !text[index].isLetter
    }
}
