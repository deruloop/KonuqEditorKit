import UIKit

/// A language a code block can be in, and how its text is taken apart for coloring. This
/// is a reader of words, not a compiler: comments, strings, numbers, keywords and names.
struct CodeLanguage {
	/// What the note is saved with, after the three backticks.
	let id: String
	let name: String
	/// Other names for it in notes written elsewhere.
	var aliases: [String] = []
	fileprivate var keywords: Set<String> = []
	fileprivate var ignoresCase = false
	/// Capitalized words are types, words before a parenthesis are functions.
	fileprivate var hasNames = true
	fileprivate let pattern: String

	enum Token: Int { case comment = 1, string, number, property, word, type, function, keyword }

	// MARK: - Finding one

	/// nil for plain text and for languages not known here, which stay as they are.
	static func named(_ info: String) -> CodeLanguage? {
		guard let word = info.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "{" || $0 == "," }).first.map(String.init) else { return nil }
		return all.first { $0.id == word || $0.aliases.contains(word) }
	}

	/// The name on the block: an unknown language is called what the note calls it.
	static func title(_ info: String) -> String {
		named(info)?.name ?? (info.isEmpty ? L.t("Plain text") : info)
	}

	// MARK: - Reading

	private static var expressions: [String: NSRegularExpression] = [:]

	func tokens(in text: String, range: NSRange) -> [(NSRange, Token)] {
		let expression: NSRegularExpression
		if let known = Self.expressions[id] { expression = known } else {
			guard let made = try? NSRegularExpression(pattern: pattern, options: ignoresCase ? [.anchorsMatchLines, .caseInsensitive] : .anchorsMatchLines) else { return [] }
			Self.expressions[id] = made
			expression = made
		}
		let ns = text as NSString
		var out: [(NSRange, Token)] = []
		expression.enumerateMatches(in: text, options: [.withTransparentBounds], range: range) { match, _, _ in
			guard let match else { return }
			for group in 1...5 where group < match.numberOfRanges && match.range(at: group).length > 0 {
				guard var token = Token(rawValue: group) else { return }
				let found = match.range(at: group)
				if token == .word {
					let word = ns.substring(with: found)
					if keywords.isEmpty || keywords.contains(ignoresCase ? word.lowercased() : word) {
						token = .keyword
					} else if hasNames, let first = word.first(where: { $0 != "_" }), first.isUppercase {
						token = .type
					} else if hasNames, NSMaxRange(found) < NSMaxRange(range), ns.character(at: NSMaxRange(found)) == 40 {
						token = .function
					} else { return }
				}
				out.append((found, token))
				return
			}
		}
		return out
	}

	// MARK: - Colors

	static func color(_ token: Token) -> UIColor {
		switch token {
		case .comment: return KonuqEditor.theme.secondaryText
		case .string: return string
		case .number: return number
		case .property: return property
		case .type: return type
		case .function: return function
		case .keyword: return keyword
		case .word: return KonuqEditor.theme.primaryText
		}
	}

	private static func pair(_ light: UInt32, _ dark: UInt32) -> UIColor {
		func color(_ hex: UInt32) -> UIColor { UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
		return UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) }
	}

	private static let keyword = pair(0x8C3A86, 0xD9A0DA)
	private static let string = pair(0x3A6B35, 0xA5CC94)
	private static let number = pair(0x965000, 0xE8B57E)
	private static let property = pair(0x3350A0, 0xA3B8F2)
	private static let type = pair(0x1B6379, 0x8ACBDD)
	private static let function = pair(0x3350A0, 0xA3B8F2)

	// MARK: - Languages

	// Every pattern has the same five groups: comment, string, number, property, word.
	// Lines in a block end with U+2028, which `.` and `$` already treat as a line's end.

	private static let slashes = #"//.*|/\*[\s\S]*?(?:\*/|\z)"#
	private static let hash = #"(?<![^\s;])#.*"#
	private static let double = #""(?:\\.|[^"\\\n\u2028])*+"?"#
	private static let single = #"'(?:\\.|[^'\\\n\u2028])*+'?"#
	private static let character = #"'(?:\\[^'\n\u2028]*|[^'\\\n\u2028])'"#
	private static let triple = "\"\"\"[\\s\\S]*?(?:\"\"\"|\\z)"
	private static let backtick = #"`(?:\\[\s\S]|[^`\\])*+`?"#
	private static let digits = #"\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)[a-zA-Z%]*"#
	private static let never = #"(?!)"#

	private static func pattern(comment: String, string: String, number: String = digits, property: String = never, word: String = #"[\p{L}_$][\p{L}\p{N}_$]*"#) -> String {
		"(\(comment))|(\(string))|(\(number))|(\(property))|(\(word))"
	}

	private static func words(_ list: String) -> Set<String> { Set(list.split(separator: " ").map(String.init)) }

	private static let script = "async await break case catch class const continue debugger default delete do else export extends false finally for from function get if import in instanceof let new null of return set static super switch this throw true try typeof undefined var void while with yield"
	private static let c = "auto bool break case char const continue default do double else enum extern false float for goto if inline int long NULL register return short signed sizeof static struct switch true typedef union unsigned void volatile while"

	/// By name, as the menu lists them.
	static let all: [CodeLanguage] = [
		CodeLanguage(id: "bash", name: "Bash", aliases: ["sh", "shell", "zsh", "console"], keywords: words("if then elif else fi for while until do done case esac in function return exit local export readonly unset shift break continue source alias echo cd set sudo true false"), hasNames: false,
			pattern: pattern(comment: hash, string: double + #"|'[^']*'?"#, property: #"\$\{[^}\n\u2028]*\}?|\$[\w@#?*!-]+|(?<=\s)--?[A-Za-z][\w-]*"#, word: #"[A-Za-z_][\w-]*"#)),
		CodeLanguage(id: "c", name: "C", aliases: ["h"], keywords: words(c),
			pattern: pattern(comment: slashes, string: double + "|" + character, property: #"^[ \t]*#[ \t]*\w+"#)),
		CodeLanguage(id: "cpp", name: "C++", aliases: ["c++", "cc", "hpp", "cxx"], keywords: words(c + " and catch class concept constexpr const_cast decltype delete dynamic_cast explicit export final friend mutable namespace new noexcept not nullptr operator or override private protected public reinterpret_cast requires static_cast template this throw try typeid typename using virtual"),
			pattern: pattern(comment: slashes, string: double + "|" + character, property: #"^[ \t]*#[ \t]*\w+"#)),
		CodeLanguage(id: "css", name: "CSS", aliases: ["scss", "less"], hasNames: false,
			pattern: pattern(comment: #"/\*[\s\S]*?(?:\*/|\z)"#, string: double + "|" + single, number: #"#[0-9a-fA-F]{3,8}\b(?=[^{}]{0,200}[;}])|(?<![\w-])-?(?:\d+\.?\d*|\.\d+)(?:%|[a-z]+)?"#, property: #"@[\w-]+|(?<![\w-])[\w-]++(?=\s*:[^{}]{0,200}(?:[;}]|\z))"#, word: never)),
		CodeLanguage(id: "go", name: "Go", aliases: ["golang"], keywords: words("any bool break byte case chan const continue default defer else error fallthrough false float32 float64 for func go goto if import int int32 int64 interface map nil package range return rune select string struct switch true type uint uint64 var"),
			pattern: pattern(comment: slashes, string: double + "|" + backtick + "|" + character)),
		CodeLanguage(id: "html", name: "HTML", aliases: ["xml", "svg", "htm"], hasNames: false,
			pattern: pattern(comment: #"<!--[\s\S]*?(?:-->|\z)"#, string: #"(?<==)"[^"]*"?|(?<==)'[^']*'?"#, number: #"&#?\w+;"#, property: #"(?<=\s)[\w:@-]+(?==)"#, word: #"</?[A-Za-z!][\w:-]*|/?>"#)),
		CodeLanguage(id: "java", name: "Java", keywords: words("abstract assert boolean break byte case catch char class continue default do double else enum extends false final finally float for if implements import instanceof int interface long native new null package private protected public record return short static super switch synchronized this throw throws transient true try var void volatile while"),
			pattern: pattern(comment: slashes, string: triple + "|" + double + "|" + character, property: #"@\w+"#)),
		CodeLanguage(id: "javascript", name: "JavaScript", aliases: ["js", "jsx", "mjs", "node"], keywords: words(script),
			pattern: pattern(comment: slashes, string: double + "|" + single + "|" + backtick)),
		CodeLanguage(id: "json", name: "JSON", aliases: ["json5", "jsonc"], keywords: words("true false null"), hasNames: false,
			pattern: pattern(comment: slashes, string: #""(?:\\.|[^"\\\n\u2028])*+"(?!\s*:)|"(?:\\.|[^"\\\n\u2028])*+$"#, number: #"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#, property: #""(?:\\.|[^"\\\n\u2028])*+"(?=\s*:)"#)),
		CodeLanguage(id: "kotlin", name: "Kotlin", aliases: ["kt", "kts"], keywords: words("abstract as break by catch class companion const constructor continue data do else enum false final finally for fun if import in init inline interface internal is it lateinit null object open operator out override package private protected public return sealed super suspend this throw true try typealias val var when while"),
			pattern: pattern(comment: slashes, string: triple + "|" + double + "|" + character, property: #"@\w+"#)),
		CodeLanguage(id: "php", name: "PHP", keywords: words("abstract and array as break case catch class clone const continue declare default do echo else elseif enum extends false final finally fn for foreach function global if implements include instanceof interface isset match namespace new null or print private protected public readonly require require_once return static switch this throw trait true try unset use var while yield"),
			pattern: pattern(comment: slashes + #"|(?<![^\s;])#(?!\[).*"#, string: double + "|" + single, property: #"\$\w+|<\?(?:php|=)?|\?>"#, word: #"[\p{L}_][\p{L}\p{N}_]*"#)),
		CodeLanguage(id: "python", name: "Python", aliases: ["py", "python3"], keywords: words("False None True and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return self try while with yield"),
			pattern: pattern(comment: #"#.*"#, string: triple + #"|'''[\s\S]*?(?:'''|\z)|"# + double + "|" + single, property: #"^[ \t]*@[\w.]+"#)),
		CodeLanguage(id: "rust", name: "Rust", aliases: ["rs"], keywords: words("as async await bool break char const continue crate dyn else enum extern false f32 f64 fn for i32 i64 if impl in let loop match mod move mut pub ref return self Self static str struct super trait true type u8 u32 u64 unsafe use usize where while"),
			pattern: pattern(comment: slashes, string: #""(?:\\[\s\S]|[^"\\])*+"?|"# + character, property: #"#!?\[[^\]\n\u2028]*\]?|'\w+|\w+!(?=[\(\[{])"#)),
		CodeLanguage(id: "sql", name: "SQL", aliases: ["mysql", "postgres", "postgresql", "sqlite"], keywords: words("add all alter and as asc begin between by case column commit constraint create cross database default delete desc distinct drop else end exists foreign from full group having if in index inner insert into is join key left like limit not null offset on or order outer primary references returning right rollback select set table then transaction union unique update using values view when where with"), ignoresCase: true, hasNames: false,
			pattern: pattern(comment: #"--.*|/\*[\s\S]*?(?:\*/|\z)"#, string: #"'(?:''|[^'])*+'?"#, property: #""[^"\n\u2028]*"?"#)),
		CodeLanguage(id: "swift", name: "Swift", keywords: words("actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func get guard if import in indirect init inout internal is lazy let mutating nil nonisolated open operator override private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws true try typealias unowned var weak where while"),
			pattern: pattern(comment: slashes, string: triple + "|" + double, property: #"[@#][A-Za-z]\w*"#)),
		CodeLanguage(id: "typescript", name: "TypeScript", aliases: ["ts", "tsx"], keywords: words(script + " abstract any as boolean declare enum implements infer interface is keyof namespace never number private protected public readonly satisfies string symbol type unknown"),
			pattern: pattern(comment: slashes, string: double + "|" + single + "|" + backtick, property: #"@\w+"#)),
		CodeLanguage(id: "yaml", name: "YAML", aliases: ["yml"], keywords: words("true false null yes no on off"), hasNames: false,
			pattern: pattern(comment: #"(?<!\S)#.*"#, string: double + #"|(?<![\w])'(?:''|[^'\n\u2028])*+'?"#, number: #"(?<![\w.-])-?\d+(?:\.\d+)?(?![\w.:-])"#, property: #"(?<![^\s\-])[\w./$-]++(?=\s*:(?:\s|\z))|(?<=\s)[&*][\w-]+"#, word: #"[A-Za-z_][\w-]*"#))
	]
}
