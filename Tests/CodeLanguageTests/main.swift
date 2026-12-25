import Foundation

// CodeLanguage.swift の単体テスト。
//   swiftc Sources/CodeLanguage.swift Tests/CodeLanguageTests/main.swift -o /tmp/code_language_tests && /tmp/code_language_tests

var failures = 0
func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if got == want { print("ok   \(name)") } else { print("FAIL \(name)\n  期待: \(want)\n  結果: \(got)"); failures += 1 }
}

func tokens(_ ext: String, _ text: String, _ kind: CodeTokenKind) -> [String] {
    let ns = text as NSString
    return CodeLanguage.forExtension(ext)!.tokens(in: ns, range: NSRange(location: 0, length: ns.length))
        .filter { $0.kind == kind }.map { ns.substring(with: $0.range) }
}
func outline(_ ext: String, _ text: String) -> [String] {
    CodeLanguage.forExtension(ext)!.outline(of: text)!.map { "\($0.lineNumber):\($0.level):\($0.title)" }
}

// 色分け: Java
check("java: 予約語", tokens("java", "public class A { int x = classy; }", .keyword), ["public", "class", "int"])
check("java: 文字列の中のコメント", tokens("java", "String u = \"http://a\"; // 注 \"x\"", .comment), ["// 注 \"x\""])
check("java: 範囲コメント", tokens("java", "/** @see A\n * \"x */ int a;", .comment), ["/** @see A\n * \"x */"])
check("java: 文字リテラル", tokens("java", "char c = '\"'; char d = '\\''; int e;", .string), ["'\"'", "'\\''"])
check("java: テキストブロック", tokens("java", "var s = \"\"\"\n a \"b\" // c\n \"\"\"; int x;", .string), ["\"\"\"\n a \"b\" // c\n \"\"\""])
check("java: アノテーション", tokens("java", "@Override\n@Table(name = \"t\")", .annotation), ["@Override", "@Table"])
check("java: 閉じていない文字列は次の行に続かない", tokens("java", "a = \"x\nint b;", .keyword), ["int"])
// 色分け: JavaScript / React
check("js: i-- と #x はコメントではない", tokens("js", "i--; this.#x = 1; // y", .comment), ["// y"])
check("jsx: タグ", tokens("jsx", "return <Button.Icon a=\"b\"><p>Don't it's</p></Button.Icon>;", .tag), ["<Button.Icon", "<p", "</p", "</Button.Icon"])
check("jsx: フラグメント", tokens("jsx", "(<><b/></>)", .tag), ["<>", "<b", "</>"])
check("jsx: 本文の URL", tokens("jsx", "<p>https://a.example</p>", .comment), [])
check("tsx: 型引数はタグではない", tokens("tsx", "const [a] = useState<string>(''); if (a < b) {}", .tag), [])
check("ts: 型の予約語", tokens("ts", "interface P { readonly a: string }", .keyword), ["interface", "readonly", "string"])
check("js: 正規表現", tokens("js", "x.replace(/[\"/]/g, a / b / c) // z", .string), ["/[\"/]/g"])
check("js: 正規表現の後ろのコメント", tokens("js", "x.replace(/\"/g) // z", .comment), ["// z"])
check("js: テンプレート", tokens("js", "`a\n${b} // c` + d", .string), ["`a\n${b} // c`"])
check("js: メンバー名", tokens("js", "a.default; [...new Set()]", .keyword), ["new"])
// 色分け: その他
check("sql", tokens("sql", "select 'it''s' from t -- c", .keyword), ["select", "from"])
check("sh", tokens("sh", "echo $# a#b # c", .comment), ["# c"])
check("py", tokens("py", "x = '''a\n# b''' # c", .comment), ["# c"])
check("json", tokens("json", "{\"a\": true, \"b\": \"x // y\"}", .string), ["\"a\"", "\"b\"", "\"x // y\""])
check("日本語の識別子", tokens("java", "int 金額return = 1; return 金額return;", .keyword), ["int", "return"])
// 途中の行だけを求めても、手前で始まったコメントを引き継ぐ
do {
    let text = "/* a\n int b\n*/ int c" as NSString
    let r = text.range(of: " int b")
    let found = CodeLanguage.forExtension("java")!.tokens(in: text, range: r)
    check("途中の行", found.map(\.kind), [.comment])
}
// 途中で切れた入力でも落ちない
let nasty = "/* \"\"\" ' \\ \" ` ${ < </ <> @ // --> \\\" ''' [ / \\"
for ext in ["java", "tsx", "py", "sql", "sh", "swift", "json", "css"] {
    let ns = nasty as NSString
    for start in 0...ns.length {
        let piece = ns.substring(from: start) as NSString
        for end in 0...piece.length {
            let part = piece.substring(to: end) as NSString
            for t in CodeLanguage.forExtension(ext)!.tokens(in: part, range: NSRange(location: 0, length: part.length)) where NSMaxRange(t.range) > part.length {
                check("\(ext): 範囲外 \(part)", NSMaxRange(t.range), part.length)
            }
        }
    }
}

// 見出し
check("java: 見出し", outline("java", """
package a;
/** class Fake { */
@Service
public class OrderService extends Base {
    private final Map<String, Integer> map = new HashMap<>();
    public OrderService(Repo repo) {
        super(repo);
    }
    @Override public List<Order> find(String id,
            int limit) throws IOException {
        if (id == null) { return run(id); }
        String s = "void x() {";
        return new ArrayList<>();
    }
    <T> T[] all();
    enum Color { RED(1), BLUE(2); Color(int n) {} }
    record Point(int x, int y) {}
}
"""), [
    "4:0:public class OrderService extends Base",
    "6:1:public OrderService(Repo repo)",
    "9:1:@Override public List<Order> find(String id,",
    "15:1:<T> T[] all();",
    "16:1:enum Color { RED(1), BLUE(2); Color(int n) {} }",
    "17:1:record Point(int x, int y) {}"
])
check("tsx: 見出し", outline("tsx", """
# x
import React from 'react';
type Props = { a: string };
export default function App({ a }: Props) {
  const [n, setN] = useState(0);
  const total = (n + 1) * 2;
  const names = list.map((x) => x.name);
  const handleClick = async (e: Event) => {
    if (n) { run(); }
  };
  useEffect(() => {
    const load = () => 1;
  }, []);
  return <div onClick={handleClick}>a</div>;
}
const Memo = React.memo(({ a }) => <p>{a}</p>);
export const useThing = (
  a
) => a;
class Store {
  get(key) {
    return key;
  }
}
"""), [
    "3:0:type Props = { a: string };",
    "4:0:export default function App({ a }: Props)",
    "8:1:const handleClick = async (e: Event) =>",
    "12:2:const load = () => 1;",
    "16:0:const Memo = React.memo(({ a }) => <p>{a}</p>);",
    "17:0:export const useThing = (",
    "20:0:class Store",
    "21:1:get(key)"
])
check("見出し: CRLF の行番号", outline("java", "\r\nclass A {\r\n  void b() {}\r\n}"), ["2:0:class A", "3:1:void b() {}"])

// 自動字下げ
func enter(_ before: String, _ after: String = "", ext: String = "java", unit: String = "  ", nl: String = "\n") -> String {
    let r = AutoIndent.newline(before: before, after: after, newline: nl, unit: unit, ext: ext)
    let ns = r.text as NSString
    return ns.substring(to: r.caretOffset) + "|" + ns.substring(from: r.caretOffset)
}
check("字下げ: 引き継ぐ", enter("    a;"), "\n    |")
check("字下げ: { の後ろ", enter("  if (a) {"), "\n    |")
check("字下げ: { } の間", enter("  if (a) {", "}"), "\n    |\n  ")
check("字下げ: CRLF", enter("{", "}", nl: "\r\n"), "\r\n  |\r\n")
check("字下げ: タブ", enter("\tfoo(", unit: "\t"), "\n\t\t|")
check("字下げ: 行頭", enter("  ", "  a"), "\n|")
check("字下げ: JSX のタグ", enter("  <div className=\"a\">", "</div>", ext: "jsx"), "\n    |\n  ")
check("字下げ: 閉じたタグ", enter("  <br />", ext: "jsx"), "\n  |")
check("字下げ: 終了タグ", enter("  <p>a</p>", ext: "jsx"), "\n  |")
check("字下げ: アロー関数の途中", enter("  const f = () =>", ext: "jsx"), "\n  |")
check("字下げ: HTML の input", enter("  <input>", ext: "html"), "\n  |")
check("字下げ: Python", enter("def a():", ext: "py"), "\n  |")
check("字下げの対象", ["java", "TSX", "txt", "log", "md", "csv", ""].map(AutoIndent.isEnabled), [true, true, false, false, false, false, false])
check("幅: 2 文字", AutoIndent.unit(in: "a {\n  b {\n    c"), "  ")
check("幅: 4 文字", AutoIndent.unit(in: "/**\n * x\n */\na {\n    b\n        c"), "    ")
check("幅: 手がかりなし", AutoIndent.unit(in: "a {\n}"), "\t")
check("閉じ括弧", AutoIndent.closingIndent(for: "}", in: "  if {\n    a {}\n    " as NSString, at: 17), "  ")
check("閉じ括弧: 対応なし", AutoIndent.closingIndent(for: "}", in: "a\n  " as NSString, at: 2), nil)

// コメントの切替
func toggled(_ ext: String, _ lines: [String]) -> [String] {
    CommentToggle.toggle(lines, style: CommentToggle.style(forExtension: ext, firstLine: lines[0])!)
}
func roundTrip(_ name: String, _ ext: String, _ lines: [String], _ want: [String]) {
    check(name, toggled(ext, lines), want)
    check(name + " (戻す)", toggled(ext, want), lines)
}
roundTrip("コメント: java", "java", ["  if (a) {", "", "    b();", "  }"], ["  // if (a) {", "", "  //   b();", "  // }"])
roundTrip("コメント: 一部だけコメント", "java", ["// a", "b"], ["// // a", "// b"])
roundTrip("コメント: JSX のタグ", "jsx", ["  <div>", "    <p/>", "  </div>"], ["  {/* <div> */}", "    {/* <p/> */}", "  {/* </div> */}"])
roundTrip("コメント: html", "html", ["<p>a</p>"], ["<!-- <p>a</p> -->"])
roundTrip("コメント: css", "css", ["  a: b;"], ["  /* a: b; */"])
roundTrip("コメント: sql", "sql", ["select 1"], ["-- select 1"])
check("コメント: 空白なし", toggled("java", ["//a"]), ["a"])
check("コメント: 短い範囲コメント", toggled("css", ["/**/"]), [""])
check("コメント: 閉じ記号を含む行は変えない", toggled("css", ["a: b; /* c */"]), ["a: b; /* c */"])
check("コメント: 対象外", CommentToggle.style(forExtension: "txt", firstLine: "a"), nil)

// 大きなファイルの末尾を編集したときも、先頭からの読み直しが入力の邪魔にならない
do {
    let big = String(repeating: "    public int value(String a) { return a.length(); } // x\n", count: 7_000) as NSString
    let start = Date()
    for _ in 0..<10 { _ = CodeLanguage.forExtension("java")!.tokens(in: big, range: NSRange(location: big.length - 60, length: 60)) }
    print(String(format: "計測: %d 文字の末尾 1 行 %.1f ms", big.length, Date().timeIntervalSince(start) * 100))
}

print(failures == 0 ? "すべて成功" : "\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
