import re,sys,glob
root=sys.argv[1]
targets={
 'Models.swift':['static func detectIfAny','private static func countLines'],
 'SyntaxAndMarkdown.swift':['static func highlight(','static func highlight(lines','static func highlightEdited','static func shiftCursorOverlays','private static func applyChangedAttributes','static func updateCursorOverlays','private static func applyRegex','static func enumerateURLs'],
 'EditorViews.swift':['private func cachedLinesAndStarts','func pixelXFor','func notifyCursor()','override func didChangeText()','override func drawBackground(in rect','private func drawInvisibleMarks','func charHexUnderCursor'],
 'MainWindowController.swift':['private func syncEditorToActiveTab','private func layoutAllSubviews'],
}
for f,ts in targets.items():
    p=f'{root}/{f}'; L=open(p).read().split('\n')
    for t in ts:
        i=next((i for i,l in enumerate(L) if t in l),None)
        if i is None: continue
        while not L[i].rstrip().endswith('{'): i+=1
        name=re.search(r'func (\w+)',t).group(1)
        L.insert(i+1,f'let _pp = Prof("{name}"); defer {{ _pp.end() }}')
    s='\n'.join(L)
    if f=='Models.swift':
        s=s.replace('var isDirty: Bool { text != savedText }','var isDirty: Bool { let _pp = Prof("isDirty"); defer { _pp.end() }; return text != savedText }')
        s+='''
struct Prof {
    static var stack: [(String, Double)] = []
    static var excl: [String: (Double, Int)] = [:]
    let name: String; let t0: Double
    init(_ n: String) { name = n; t0 = CFAbsoluteTimeGetCurrent(); Prof.stack.append((n, 0)) }
    func end() {
        let d = CFAbsoluteTimeGetCurrent() - t0
        let (_, child) = Prof.stack.removeLast()
        let o = Prof.excl[name] ?? (0, 0)
        Prof.excl[name] = (o.0 + d - child, o.1 + 1)
        if !Prof.stack.isEmpty { Prof.stack[Prof.stack.count - 1].1 += d }
    }
    static func reset() { excl = [:] }
    static func report(reps: Int) {
        for (k, v) in excl.sorted(by: { $0.value.0 > $1.value.0 }) where v.0 * 1000 / Double(reps) > 0.3 {
            print(String(format: "      %8.1f ms  x%.1f  %@", v.0 * 1000 / Double(reps), Double(v.1) / Double(reps), k))
        }
    }
}
'''
    if f=='SyntaxAndMarkdown.swift':
        s=s.replace('        textStorage.fixAttributes(in: fullRange)\n','        do { let _pf = Prof("fixAttributes"); textStorage.fixAttributes(in: fullRange); _pf.end() }\n')
    if f=='EditorViews.swift':
        # NSTextView 本体の描画 (super.draw)
        s=s.replace('        super.draw(dirtyRect)\n        drawInvisibleMarks','        do { let _pf = Prof("AppKit draw"); super.draw(dirtyRect); _pf.end() }\n        drawInvisibleMarks')
        s=s.replace('        super.insertText(insertString, replacementRange: replacementRange)\n    }','        do { let _pf = Prof("AppKit insertText"); super.insertText(insertString, replacementRange: replacementRange); _pf.end() }\n    }')
        g=s.index('final class LineNumberGutterView'); h=s.index('override func draw(_ dirtyRect: NSRect) {',g); e=s.index('{',h)+1
        s=s[:e]+'\nlet _pp = Prof("gutter draw"); defer { _pp.end() }'+s[e:]
    if f=='MainWindowController.swift':
        s=s.replace('        refreshAfterEdit()\n','        do { let _pf = Prof("refreshAfterEdit"); refreshAfterEdit(); _pf.end() }\n',1); s=s.replace('        activeTab.text = textView.string\n','        do { let _pf = Prof("text copy"); activeTab.text = textView.string; _pf.end() }\n',1)
    open(p,'w').write(s)
