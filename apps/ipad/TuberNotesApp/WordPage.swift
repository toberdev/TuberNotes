import CoreGraphics
import Foundation
import TNFormat
import TNRender

/// The script of ours that makes pages of the one long page the system makes
/// of a document (`OfficePrinter`). The document's own never run.
///
/// It is handed what the document says that the page doesn't (`WordFacts`), as
/// JSON in `facts`; the formulas as outlines in `formulas`; the rules for the
/// fonts the iPad lacks in `fonts`; and in `lines` how high a line of each of
/// those is, by its name, as a share of its size.
///
/// Words, tables and pictures are taken into pages one after another, and what
/// a page has no room for is split at a line or a row and goes on. A page ends
/// where Word's did when it saved the file, if it says, and what is then a
/// little too long is drawn a little smaller. Everything is measured as the
/// system has laid it out, so nothing here knows how wide a letter is.
enum WordPage {
    static let layOut = #"""
        const told = JSON.parse(facts), mm = (value) => value + "px"
        for (const sheet of document.querySelectorAll("style")) document.head.append(sheet)
        const style = document.createElement("style")
        style.textContent = fonts + `
            body { margin: 0 !important; font-size: 12px; background: white }
            .tn-page { position: relative; overflow: hidden; contain: layout size }
            .tn-page > * { position: absolute }
            .tn-words { font-kerning: none; font-variant-ligatures: none; overflow-wrap: break-word; transform-origin: 0 0; --high: 1.15; font-family: "Times New Roman" }
            .tn-words span { line-height: var(--fixed, calc(var(--high) * var(--line, 1) * 1em)) }
            .tn-words .tn-tab { display: inline-block; padding: 0 !important; line-height: 0; text-indent: 0; box-sizing: border-box }
            .tn-words a { color: inherit; text-decoration: none }
            .tn-words table { border-collapse: collapse }
            .tn-object { display: block; box-sizing: border-box; text-align: left; text-indent: 0 }
            .tn-inline { display: inline-block; position: relative; text-indent: 0 }
            .tn-said { position: absolute; left: 0; top: 0; color: transparent; white-space: nowrap; line-height: 1; transform-origin: 0 0 }
            .tn-math { display: inline-block; position: relative; text-indent: 0; line-height: 0 }
            .tn-words rt, .tn-words rt span { line-height: 1 }
            .tn-rule { width: 144px; border-top: 0.5px solid black; margin: 3px 0 }`
        document.head.append(style)

        // MARK: The long page

        let own = [...document.body.children].filter((part) => !["STYLE", "SCRIPT"].includes(part.tagName))
        const isWrapped = own.length === 1 && own[0].tagName === "DIV" && parseFloat(getComputedStyle(own[0]).width) > 0 && getComputedStyle(own[0]).overflow !== "visible"
        // The system writes rich text larger than it is, by as much as what is
        // at its end says that is a hundred points high.
        let share = 1
        if (!isWrapped) {
            const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
            let size = null
            while (walk.nextNode()) if (walk.currentNode.data.includes("\#(SlideMarkup.open)s")) size = walk.currentNode
            if (size) {
                const run = size.parentElement, line = run.closest("p")
                share = 100 / parseFloat(getComputedStyle(run).fontSize)
                size.remove()
                if (line && !line.textContent.trim() && !line.querySelector("img")) { line.remove(); own = own.filter((part) => part !== line) }
            }
        }
        if (!told.sections.length) {
            const paper = isWrapped ? getComputedStyle(own[0]) : null, points = (name, or) => paper ? parseFloat(paper[name]) : or
            const width = points("width", 468) + points("paddingLeft", 72) + points("paddingRight", 72)
            const height = [[612, 792], [595, 842], [612, 1008], [842, 1191]].flatMap(([a, b]) => [[a, b], [b, a]]).find(([a]) => Math.abs(a - width) < 2)?.[1] ?? Math.round(width * 1.294)
            told.sections = [{
                width, height, top: Math.max(points("paddingTop", 72), 36), bottom: points("paddingBottom", 72), left: points("paddingLeft", 72), right: points("paddingRight", 72),
                header: 36, footer: 36, columns: [], heads: {}, feet: {}, numbers: "decimal",
            }]
        }
        const long = document.createElement("div")
        long.className = "tn-words"
        long.append(...(isWrapped ? own[0].childNodes : own))
        document.body.replaceChildren(long)
        const make = (kind, name) => { const made = document.createElement(kind); made.className = name; return made }

        // How high a line is: as high as its font says, where the system takes
        // a fifth more than the size for every font, and so many times that.
        const probe = make("div", ""), heights = new Map(Object.entries(lines))
        probe.textContent = "x"
        probe.style.cssText = "position: absolute; visibility: hidden; font-size: 1000px; line-height: normal"
        document.body.append(probe)
        const high = (name) => {
            const key = name.toLowerCase()
            if (!heights.has(key)) {
                probe.style.fontFamily = `"${name}"`
                heights.set(key, probe.getBoundingClientRect().height / 1000)
            }
            return heights.get(key)
        }
        for (const sheet of document.styleSheets) for (const rule of sheet.cssRules) {
            if (!isWrapped || !/^\.s\d+/.test(rule.selectorText ?? "")) continue
            const now = rule.style
            if (now.fontFamily) now.setProperty("--high", high(now.fontFamily.split(",")[0].replace(/^\s*["']|["']\s*$/g, "")))
            if (now.borderWidth === "thin") now.borderWidth = "0.5px"
            for (const side of ["Top", "Right", "Bottom", "Left"]) {
                const width = { thin: 0.5, medium: 1.5, thick: 3 }[now[`border${side}Width`]]
                if (width) now[`border${side}Width`] = mm(width)
            }
            if (now.verticalAlign === "super" || now.verticalAlign === "sub") now.setProperty("line-height", 0)
            if (!now.textIndent) continue
            const lines = parseFloat(now.lineHeight) * 200
            now.setProperty("--fixed", lines >= 20000 ? mm((lines - 20000) / 20) : "initial")
            now.setProperty("--line", lines >= 10000 || !lines ? 1 : lines / 240)
            now.lineHeight = lines >= 10000 && lines < 20000 ? mm((lines - 10000) / 20) : lines >= 20000 ? mm((lines - 20000) / 20) : 0
            // Word adds the space after one paragraph to the space before the
            // next, and margins would share it.
            Object.assign(now, { paddingTop: now.marginTop, paddingBottom: now.marginBottom, marginTop: 0, marginBottom: 0 })
        }

        // MARK: Marks

        const said = new WeakMap(), walk = document.createTreeWalker(long, NodeFilter.SHOW_TEXT), marked = []
        while (walk.nextNode()) {
            const words = walk.currentNode
            if (words.data.includes("\#(SlideMarkup.open)")) marked.push(words)
            // Where a section ends the system leaves a sign with no look.
            else if (words.data.includes("\f")) words.data = words.data.replaceAll("\f", "")
        }
        const found = []
        for (const words of marked) {
            const run = words.parentElement, look = getComputedStyle(run), parts = []
            for (const part of words.data.split(/(\#(SlideMarkup.open)[a-z]\d*\#(SlideMarkup.close))/)) {
                if (!part.startsWith("\#(SlideMarkup.open)")) { if (part) parts.push(part); continue }
                const mark = make("i", "tn-mark")
                Object.assign(mark, { kind: part[1], number: Number(part.slice(2, -1) || 0), size: parseFloat(look.fontSize), color: look.color, run: run.cloneNode(false) })
                parts.push(mark)
                found.push(mark)
            }
            words.replaceWith(...parts)
            // A number is a word like those beside it. The others are nothing.
            if (run.tagName === "SPAN" && run.childNodes.length === 1 && !"ij".includes(run.firstChild.kind ?? "i")) run.replaceWith(run.firstChild)
        }
        // Whether Word has said where its pages ended, there being only one.
        const hasWord = found.some((mark) => mark.kind === "l"), objects = new Map(), parts = [], tables = [], block = (part) => { while (part && part.parentElement !== long) part = part.parentElement; return part }
        for (const mark of found) {
            const number = mark.number
            if (mark.kind === "p") {
                const paragraph = mark.parentElement.closest("p, div"), facts = { ...told.paragraphs[number] }
                // Before the first of ours the system puts a list's number.
                const first = paragraph.firstElementChild
                if (first.tagName === "SPAN" && first.kind === undefined && first.textContent.trim()) facts.label = first
                facts.empty = mark.run
                said.set(paragraph, facts)
                mark.remove()
            } else if (mark.kind === "t") {
                let table = mark.closest("table")
                tables.push([table, told.tables[number], mark])
            } else if (mark.kind === "i" || mark.kind === "j") {
                mark.className = mark.kind === "i" ? "tn-number" : "tn-count"
                mark.style.fontStyle = "inherit"
                mark.textContent = "0"
            } else if (mark.kind === "n") {
                mark.className = "tn-note"
                mark.dataset.part = told.notes[number]
            } else if (mark.kind === "m") {
                mark.replaceWith(formula(formulas[number], mark))
            } else if (mark.kind === "o") {
                const inside = []
                for (let next = mark.nextSibling; next && next.kind !== "z"; next = next.nextSibling) inside.push(next)
                object(mark, told.objects[number], inside, number)
            } else if (mark.kind === "z") mark.remove()
            else if (mark.kind === "e") block(mark).replaceWith(make("div", "tn-rule"))
            else if (mark.kind === "h") parts.push([number, block(mark)])
            else if (mark.kind === "w") {
                if (mark.nextElementSibling) mark.nextElementSibling.dataset.blank = 1
                mark.remove()
            } else if (mark.kind === "u") {
                const both = make("ruby", ""), above = make("rt", "")
                let into = both
                for (let next = mark.nextSibling; next && next.kind !== "x"; next = mark.nextSibling) { if (next.kind === "v") { next.remove(); into = above } else into.append(next) }
                both.append(above)
                mark.replaceWith(both)
            } else if (mark.kind === "x") mark.remove()
        }

        function formula(set, mark) {
            const inside = make("span", "tn-math")
            if (!set.path) { inside.textContent = set.words; inside.style.lineHeight = 1.2; return inside }
            const size = mark.size, width = set.width * size, height = set.height * size
            Object.assign(inside.style, { width: mm(width), height: mm(height), verticalAlign: mm((set.baseline - set.height) * size), margin: "0 1px" })
            const drawing = document.createElementNS("http://www.w3.org/2000/svg", "svg"), path = document.createElementNS("http://www.w3.org/2000/svg", "path")
            for (const [name, value] of [["width", width], ["height", height], ["viewBox", `0 0 ${set.width} ${set.height}`]]) drawing.setAttribute(name, value)
            path.setAttribute("d", set.path)
            path.setAttribute("fill", mark.color)
            drawing.style.overflow = "visible"
            drawing.append(path)
            // Its words are found where it is, as wide as it is.
            const words = make("span", "tn-said")
            words.textContent = set.words
            Object.assign(words.style, { fontSize: mm(Math.min(height, size)), top: mm(Math.max(0, height - size) / 2) })
            words.dataset.width = width
            inside.append(drawing, words)
            return inside
        }

        /// Takes what is between two marks for the object it is. One that lies
        /// free leaves the text, and the mark stays where it was.
        function object(mark, facts, inside, number) {
            // The system may have a group in a box of its own, that is where
            // the text is.
            if (facts.isGroup && inside.length === 1 && inside[0].tagName === "DIV" && getComputedStyle(inside[0]).position === "static") {
                const [holder] = inside
                inside = [...holder.childNodes]
                holder.replaceWith(...inside)
            }
            const box = make(facts.isInline ? "span" : "div", facts.isInline ? "tn-inline" : "tn-object"), only = inside.length === 1 ? inside[0] : null
            for (const part of inside) {
                if (!facts.isGroup && part.nodeType === 1) Object.assign(part.style, { position: facts.isInline && part.tagName !== "IMG" ? "relative" : "absolute", left: 0, top: 0, margin: 0, float: "none", opacity: 1 })
                else if (part.nodeType === 1) {
                    // The system counts from the text and not from the group.
                    Object.assign(part.style, { left: mm(parseFloat(part.style.left || getComputedStyle(part).left) - facts.x), top: mm(parseFloat(part.style.top || getComputedStyle(part).top) - facts.y), opacity: 1 })
                }
                box.append(part)
            }
            const lying = Math.abs(facts.turn % 180) > 45 && Math.abs(facts.turn % 180) < 135
            Object.assign(box.style, { width: mm(facts.width), height: mm(facts.height) })
            if (only?.tagName === "IMG") {
                const [top, right, bottom, left] = facts.crop ?? [0, 0, 0, 0], width = facts.width / (1 - left - right), height = facts.height / (1 - top - bottom)
                Object.assign(only.style, { width: mm(width), height: mm(height), left: mm(-left * width), top: mm(-top * height), rotate: "none", maxWidth: "none" })
                const frame = make("span", "")
                Object.assign(frame.style, { position: "absolute", left: 0, top: 0, width: mm(facts.width), height: mm(facts.height), overflow: "hidden" })
                frame.style.transform = `rotate(${facts.turn}deg) scale(${facts.flip & 1 ? -1 : 1}, ${facts.flip & 2 ? -1 : 1})`
                frame.append(only)
                box.append(frame)
                if (facts.isInline && lying) {
                    Object.assign(frame.style, { left: mm((facts.height - facts.width) / 2), top: mm((facts.width - facts.height) / 2) })
                    Object.assign(box.style, { width: mm(facts.height), height: mm(facts.width) })
                }
            } else if (only && facts.inset) {
                only.style.boxSizing = "border-box"
                only.style.padding = facts.inset.map(mm).join(" ")
                Object.assign(only.style, { width: mm(facts.width), height: mm(facts.height) })
                if (facts.stand) Object.assign(only.style, { display: "flex", flexDirection: "column", justifyContent: facts.stand === "center" ? "center" : "flex-end" })
            }
            if (facts.isInline) return mark.replaceWith(box)
            for (const part of box.querySelectorAll(".tn-mark")) if (part.kind === "z") part.remove()
            objects.set(number, box)
            mark.className = "tn-anchor"
            mark.dataset.object = number
        }

        // MARK: Paragraphs and tables

        const paragraphs = (part) => [...part.querySelectorAll("p, div")].filter((one) => said.has(one))
        const isPlain = (one) => one && said.has(one) ? said.get(one) : null
        const everyone = [long, ...objects.values()].flatMap(paragraphs)
        for (const one of everyone) {
            // One with something lying in it has a border that nobody sees.
            one.style.border = ""
            const facts = said.get(one), before = isPlain(one.previousElementSibling), after = isPlain(one.nextElementSibling)
            if (facts.isRightToLeft) {
                // The system starts it at the left. Its left and right are the
                // side it starts at and the other one.
                const { textAlign, marginLeft, marginRight } = getComputedStyle(one)
                Object.assign(one.style, { direction: "rtl", textAlign: { center: "center", justify: "justify", right: "left" }[textAlign] ?? "right", marginLeft: marginRight, marginRight: marginLeft })
            }
            if (facts.isClose && before?.style === facts.style || facts.isAutoBefore && (!one.previousElementSibling || before?.isAutoAfter || facts.label && before?.label)) one.style.paddingTop = 0
            if (facts.isClose && after?.style === facts.style || facts.isAutoAfter && (!one.nextElementSibling && one.closest("td") || facts.label && after?.label)) one.style.paddingBottom = 0
            // One with nothing in it is a line high, and so is what comes after
            // the last break of one.
            if (!one.querySelector("img, br, svg, .tn-inline, .tn-math") && !one.textContent) { facts.empty.textContent = "\u00a0"; one.append(facts.empty) }
            const last = [...one.childNodes].filter((part) => part.kind === undefined).at(-1)
            if (last?.nodeType === 1 && last.lastChild?.tagName === "BR") last.append("\u200b")
        }
        const isAlike = (a, b) => a && b && a.shade === b.shade && JSON.stringify(a.edges) === JSON.stringify(b.edges)
        for (const one of everyone) {
            const facts = said.get(one)
            if (!facts.shade && !facts.edges) continue
            const now = getComputedStyle(one), goesOn = isAlike(isPlain(one.previousElementSibling), facts), stays = isAlike(facts, isPlain(one.nextElementSibling)), edges = facts.edges ?? {}
            if (facts.shade) one.style.backgroundColor = facts.shade
            const line = (edge) => edge ? `${edge.width}px ${edge.style} ${edge.color}` : ""
            if (!goesOn) Object.assign(one.style, { marginTop: now.paddingTop, paddingTop: mm(edges.top?.gap ?? 0), borderTop: line(edges.top) })
            if (!stays) Object.assign(one.style, { marginBottom: now.paddingBottom, paddingBottom: mm(edges.bottom?.gap ?? 0), borderBottom: line(edges.bottom) })
            for (const [side, name] of [["left", "Left"], ["right", "Right"]]) {
                const edge = edges[side]
                if (edge) Object.assign(one.style, { [`border${name}`]: line(edge), [`padding${name}`]: mm(edge.gap), [`margin${name}`]: mm(parseFloat(now[`margin${name}`]) - edge.gap - edge.width) })
            }
        }
        for (const [first, facts, mark] of tables) {
            // One in the first cell of another begins in the same paragraph.
            let table = first
            for (let next = mark.nextElementSibling; next?.kind === "t"; next = next.nextElementSibling) table = table?.parentElement?.closest("table")
            mark.remove()
            if (!table) continue
            said.set(table, facts)
            const rows = [...table.rows], places = rows.map((row) => { let at = 0; return [...row.cells].map((cell) => { const place = at; at += cell.colSpan; return place }) })
            const [top, right, bottom, left] = facts.padding.map(mm)
            if (facts.isRightToLeft) table.style.direction = "rtl"
            for (const row of rows) for (const cell of row.cells) {
                cell.style.direction = "ltr"
                cell.style.padding = `${top} ${right} ${bottom} ${left}`
                if (cell.firstElementChild?.tagName === "DIV" && !said.has(cell.firstElementChild)) cell.firstElementChild.style.maxWidth = "none"
            }
            for (const [row, index, ...padding] of facts.paddings) if (rows[row]?.cells[index]) rows[row].cells[index].style.padding = padding.map(mm).join(" ")
            for (const [row, height] of facts.fixed) for (const cell of rows[row]?.cells ?? []) {
                const inside = cell.firstElementChild
                cell.style.height = mm(height)
                if (inside?.tagName === "DIV" && !said.has(inside)) Object.assign(inside.style, { overflow: "hidden", height: mm(Math.max(0, height - parseFloat(cell.style.paddingTop) - parseFloat(cell.style.paddingBottom))) })
            }
            const gone = []
            for (const [row, index, count] of facts.spans) {
                const cell = rows[row]?.cells[index], place = places[row]?.[index]
                if (!cell) continue
                const under = rows.slice(row + 1, row + count).map((next, down) => next.cells[places[row + 1 + down].indexOf(place)])
                if (under.some((next) => !next)) continue
                gone.push(...under)
                cell.rowSpan = count
                cell.style.height = "auto"
            }
            for (const cell of gone) cell.remove()
            if (facts.columns.length) {
                const columns = document.createElement("colgroup")
                for (const width of facts.columns) columns.append(Object.assign(document.createElement("col"), { width }))
                table.prepend(columns)
                facts.width = facts.columns.reduce((sum, width) => sum + width, 0)
                Object.assign(table.style, { tableLayout: "fixed", width: mm(facts.width) })
            }
        }

        // MARK: Lines, tabs and what text goes round

        const areaOf = (part) => part.getBoundingClientRect()
        /// The room a paragraph is in, without what it is moved in by.
        const roomOf = (one) => {
            const now = getComputedStyle(one), area = areaOf(one), scale = area.width / one.offsetWidth || 1
            return { left: area.left - parseFloat(now.marginLeft) * scale, right: area.right + parseFloat(now.marginRight) * scale, top: area.top, scale }
        }
        const stop = (one) => {
            const spaces = [...one.querySelectorAll("span")].filter((span) => span.style.paddingLeft && span.textContent === "\u200b" && span.closest("p, div") === one)
            const facts = said.get(one), label = facts.label, now = getComputedStyle(one), indent = parseFloat(now.textIndent), left = parseFloat(facts.isRightToLeft ? now.marginRight : now.marginLeft)
            if (label && (indent < 0 || !label.textContent.endsWith("\u200b"))) {
                label.lastChild.data = label.textContent.trimEnd()
                const space = make("span", "")
                label.after(space)
                spaces.unshift(space)
            }
            if (!spaces.length) return
            const stops = [...(facts.tabs ?? [])]
            if (indent < 0 || label && indent <= 0) stops.push({ at: left, kind: "left" })
            stops.sort((a, b) => a.at - b.at)
            for (const space of spaces) { space.textContent = ""; space.className = "tn-tab"; space.style.width = 0 }
            const { left: start, right: end } = roomOf(one)
            for (const [index, space] of spaces.entries()) {
                const at = facts.isRightToLeft ? end - areaOf(space).right : areaOf(space).left - start, next = stops.find((one) => one.at > at + 0.75)
                const place = next ?? { at: (Math.floor((at + 0.75) / told.tab) + 1) * told.tab, kind: "left" }
                let after = 0
                if (place.kind !== "left") {
                    const range = document.createRange()
                    range.setStartAfter(space)
                    if (spaces[index + 1]) range.setEndBefore(spaces[index + 1]); else range.setEndAfter(one.lastChild)
                    const areas = [...range.getClientRects()].filter((area) => area.width), line = areas.filter((area) => Math.abs(area.top - areas[0].top) < area.height)
                    if (line.length) after = Math.max(...line.map((area) => area.right)) - Math.min(...line.map((area) => area.left))
                    if (place.kind === "decimal") {
                        // What stands at the place is the point.
                        const walk = document.createTreeWalker(one, NodeFilter.SHOW_TEXT)
                        while (walk.nextNode()) {
                            const point = walk.currentNode.data.search(/[.,]\d*\s*$/)
                            if (point < 0 || !range.intersectsNode(walk.currentNode)) continue
                            const first = line[0]?.left
                            range.setEnd(walk.currentNode, point)
                            after = Math.max(0, range.getBoundingClientRect().right - (first ?? 0))
                            break
                        }
                    }
                    if (place.kind === "center") after /= 2
                }
                space.style.width = mm(Math.max(0, Math.min(place.at, Math.max(end - start, at)) - at - after))
                // A line under a space is a blank to fill in.
                if (space.dataset.blank) Object.assign(space.style, { borderBottom: "0.75px solid currentColor", verticalAlign: "-0.12em" })
                if (next?.leader) space.style.borderBottom = `0.75px ${{ dot: "dotted", middleDot: "dotted", hyphen: "dashed" }[next.leader] ?? "solid"} currentColor`
            }
        }
        /// Where an object is across, from the left of the column `room` wide
        /// that its paragraph is in.
        const across = (facts, section, column) => {
            const ways = {
                page: [-column.left, section.width], leftMargin: [-column.left, section.left], insideMargin: [-column.left, section.left],
                margin: [section.left - column.left, section.width - section.left - section.right], outsideMargin: [section.width - section.right - column.left, section.right],
                rightMargin: [section.width - section.right - column.left, section.right],
            }
            const [from, room] = ways[facts.across] ?? [0, column.width]
            const share = { left: 0, inside: 0, center: 0.5, right: 1, outside: 1 }[facts.alignX]
            return share === undefined ? from + facts.x : from + (room - facts.width) * share
        }
        const boxOf = (facts) => Math.abs(facts.turn % 180) > 45 && Math.abs(facts.turn % 180) < 135
            ? { x: (facts.width - facts.height) / 2, y: (facts.height - facts.width) / 2, width: facts.height, height: facts.width } : { x: 0, y: 0, width: facts.width, height: facts.height }
        /// Has the text of `one` go round what lies in it: something as big at
        /// that side, that nothing is drawn of.
        const clear = (one, section, column) => {
            const sides = {}, now = getComputedStyle(one), left = parseFloat(now.marginLeft), right = parseFloat(now.marginRight)
            for (const mark of one.querySelectorAll(".tn-anchor")) {
                const facts = told.objects[mark.dataset.object], box = boxOf(facts), [above, after, under, before] = facts.gap
                if (!facts.wrap || !["paragraph", "line"].includes(facts.down) || mark.closest("p, div") !== one) continue
                const x = across(facts, section, column) + box.x, y = facts.y + box.y, width = column.width
                if (x >= width || x + box.width <= 0 || y + box.height <= 0) continue
                const isLeft = x + box.width / 2 < width / 2, taken = isLeft ? x + box.width + after : width - x + before
                const isPast = facts.wrap === "past" || width - taken < 72, side = isPast || isLeft ? "left" : "right"
                const all = sides[side] ??= { width: 0, height: 0, top: Infinity }
                all.width = Math.max(all.width, isPast ? width : taken)
                all.height = Math.max(all.height, y + box.height + under)
                all.top = Math.min(all.top, Math.max(0, y - above))
            }
            for (const [side, { width, height, top }] of Object.entries(sides)) {
                const room = make("i", "tn-room")
                Object.assign(room.style, { float: side, width: mm(width), height: mm(height), shapeOutside: `inset(${top}px 0 0 0)`, [side === "left" ? "marginLeft" : "marginRight"]: mm(-(side === "left" ? left : right)) })
                one.prepend(room)
            }
        }
        const settle = (holder, section, column) => {
            for (const table of holder.querySelectorAll("table")) {
                const facts = said.get(table)
                if (!facts?.width) continue
                const room = table.parentElement === holder ? column.width : table.parentElement.clientWidth
                const far = room - facts.width, at = facts.align === "center" ? far / 2 : facts.align === "right" ? far : facts.indent - (told.isTableAtMargin ? 0 : facts.padding[3])
                table.style.marginLeft = mm(facts.isRightToLeft ? far - at : at)
            }
            for (const one of paragraphs(holder)) {
                if (!one.closest(".tn-object") && one.querySelector(".tn-anchor")) {
                    const cell = one.closest("td")
                    clear(one, section, cell ? { left: 0, width: cell.clientWidth - parseFloat(cell.style.paddingLeft) - parseFloat(cell.style.paddingRight) } : column)
                }
                stop(one)
            }
            for (const words of holder.querySelectorAll(".tn-said")) words.style.transform = `scaleX(${words.dataset.width / words.offsetWidth})`
        }

        // MARK: Taking apart

        const lineOf = (area, all) => { const middle = (area.top + area.bottom) / 2; return all.findIndex((line) => middle < line.bottom) }
        /// The lines of a paragraph, from top to bottom.
        const linesOf = (one) => {
            const range = document.createRange()
            range.selectNodeContents(one)
            const areas = [...range.getClientRects()].filter((area) => area.height > 0 && area.width > 0).sort((a, b) => a.top - b.top), all = []
            for (const area of areas) {
                const last = all.at(-1)
                if (last && Math.min(last.bottom, area.bottom) - area.top > 0.4 * Math.min(area.height, last.bottom - last.top)) {
                    last.bottom = Math.max(last.bottom, area.bottom)
                } else all.push({ top: area.top, bottom: area.bottom })
            }
            return all
        }
        const leaves = (one) => {
            const all = [], walk = document.createTreeWalker(one, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, (node) => {
                if (node.nodeType === 3) return node.data ? 1 : 3
                if (node.matches(".tn-room, .tn-anchor, .tn-note")) return 2
                return node.matches("img, br, .tn-inline, .tn-math, .tn-tab") ? 1 : 3
            })
            while (walk.nextNode()) if (!all.at(-1)?.contains(walk.currentNode)) all.push(walk.currentNode)
            return all
        }
        /// Everything in `one` from there on, as a paragraph of its own.
        const divide = (one, node, offset) => {
            const range = document.createRange(), rest = one.cloneNode(false), now = getComputedStyle(one)
            if (node.nodeType === 3) range.setStart(node, offset); else range.setStartBefore(node)
            range.setEndAfter(one.lastChild)
            if (now.textAlign === "justify") one.style.textAlignLast = "justify"
            rest.append(range.extractContents())
            Object.assign(rest.style, { paddingTop: 0, marginTop: 0, textIndent: 0 })
            Object.assign(one.style, { paddingBottom: 0, marginBottom: 0 })
            const facts = { ...(said.get(one) ?? {}) }
            delete facts.label
            said.set(rest, { ...facts, startsPage: false })
            return rest
        }
        const splitWords = (one, limit, isForced) => {
            const facts = said.get(one) ?? {}, all = linesOf(one), slack = 0.5
            let count = all.findIndex((line) => line.bottom > limit + slack)
            if (count < 0) return null
            if (!isForced) {
                if (facts.staysWhole) return one
                if (!facts.isLoose) {
                    if (all.length - count === 1) count -= 1
                    if (count < 2) count = 0
                }
            }
            if (count === 0) { if (!isForced || all.length < 2) return isForced ? null : one; count = 1 }
            const range = document.createRange(), isPast = (area) => area && (area.top + area.bottom) / 2 >= all[count].top && lineOf(area, all) >= count
            for (const leaf of leaves(one)) {
                if (leaf.nodeType === 1) { if (isPast(areaOf(leaf))) return divide(one, leaf, 0); continue }
                range.selectNodeContents(leaf)
                if (!isPast([...range.getClientRects()].at(-1))) continue
                let low = 0, up = leaf.data.length - 1
                while (low < up) {
                    const middle = (low + up) >> 1
                    range.setStart(leaf, middle)
                    range.setEnd(leaf, middle + 1)
                    const areas = range.getClientRects()
                    if (areas.length && isPast(areas[areas.length - 1])) up = middle; else low = middle + 1
                }
                return divide(one, leaf, low)
            }
            return isForced ? null : one
        }
        /// What holds a cell's words: the system puts them in a box of their own.
        const insideOf = (cell) => cell.firstElementChild?.tagName === "DIV" && !said.has(cell.firstElementChild) ? cell.firstElementChild : cell
        /// A cell after `cell`, with `rest` of it in it.
        const goOn = (cell, rest) => {
            const inside = insideOf(cell), more = cell.cloneNode(false), holder = inside === cell ? more : more.appendChild(inside.cloneNode(false))
            for (const one of [cell, more, inside, holder]) one.style.height = "auto"
            holder.append(...rest)
            return more
        }
        const splitTable = (table, limit, isForced) => {
            const facts = said.get(table) ?? { heads: 0, whole: [] }, rows = [...table.rows], ends = rows.map((row) => areaOf(row).bottom)
            let at = ends.findIndex((end) => end > limit + 0.5)
            if (at < 0) return null
            const heads = Math.min(facts.heads, rows.length - 1)
            let rest = null
            const isWhole = facts.whole.includes(at + (facts.gone ?? 0)) || rows.some((row, index) => index <= at && [...row.cells].some((cell) => cell.rowSpan > 1 && index + cell.rowSpan > at))
            if (at >= heads && (!isWhole || isForced && at === heads)) {
                const row = rows[at], next = row.cloneNode(false), cells = [...row.cells], room = limit - areaOf(row).top, isFirst = isForced && at === heads
                // A row goes on over a page where every cell has something that
                // fits, or nothing at all.
                const tall = areaOf(row).height
                if (room > 24 && tall > room && (isFirst || room > Math.min(tall * 0.15, 60))) {
                    const taken = cells.map((cell) => { const inside = insideOf(cell); return [cell, inside, cut(inside, limit - parseFloat(cell.style.paddingBottom || 0), isFirst)] })
                    const isGood = taken.some(([, , rest]) => rest.length) && taken.every(([, inside, rest]) => !rest.length || inside.childNodes.length && inside.textContent.trim() !== "")
                    if (isGood || isFirst && taken.some(([, , rest]) => rest.length)) {
                        for (const [cell, , rest] of taken) next.append(goOn(cell, rest))
                        rest = [next, ...rows.slice(at + 1)]
                    } else for (const [, inside, rest] of taken) inside.append(...rest)
                }
            }
            if (!rest) {
                if (at <= heads) { if (!isForced) return table; at = Math.max(at, heads) + 1 }
                rest = rows.slice(at)
            }
            if (!rest.length) return null
            const more = table.cloneNode(false), body = document.createElement("tbody")
            for (const part of table.querySelectorAll(":scope > colgroup")) more.append(part.cloneNode(true))
            // A cell that goes on down does so there, with what is past the
            // page's end of it. Those of a row that is split are in its second
            // half already.
            const isSplit = !rest[0].isConnected, start = isSplit ? at : rows.indexOf(rest[0])
            if (isSplit) for (const cell of rows[at].cells) cell.rowSpan = 1
            for (const [index, row] of rows.slice(0, start).entries()) for (const cell of [...row.cells]) {
                const left = index + cell.rowSpan - start
                if (left <= 0) continue
                const place = areaOf(cell).left, empty = goOn(cell, cut(insideOf(cell), limit - parseFloat(cell.style.paddingBottom || 0), false))
                cell.rowSpan -= isSplit ? left - 1 : left
                empty.rowSpan = left
                const before = [...rest[0].cells].find((other) => (facts.isRightToLeft ? place - areaOf(other).left : areaOf(other).left - place) >= -0.5 && other.isConnected)
                rest[0].insertBefore(empty, before ?? null)
            }
            for (const row of rows.slice(0, heads)) body.append(row.cloneNode(true))
            body.append(...rest)
            more.append(body)
            const gone = (facts.gone ?? 0) + start - heads
            said.set(more, { ...facts, gone })
            return more
        }
        /// How high what is still to come was where it was measured.
        const tall = new Map()
        /// Takes out of `holder` what is past `limit`, and gives it back.
        const cut = (holder, limit, isForced) => {
            const all = [...holder.children]
            let at = all.findIndex((one) => areaOf(one).bottom - (one.tagName === "TABLE" ? 0 : parseFloat(getComputedStyle(one).paddingBottom) || 0) > limit + 0.5)
            if (at < 0) return []
            const one = all[at], isFirst = isForced && at === 0, whole = areaOf(one).height
            const isHolder = !said.has(one) && one.tagName !== "TABLE" && [...one.children].some((part) => ["P", "DIV", "TABLE", "LI", "UL", "OL"].includes(part.tagName))
            let rest
            if (one.tagName === "TABLE") rest = splitTable(one, limit, isFirst)
            else if (isHolder) {
                const inside = cut(one, limit, isFirst)
                rest = inside.length === one.childNodes.length + inside.length && !isFirst ? (one.append(...inside), one) : null
                if (!rest && inside.length) { rest = one.cloneNode(false); rest.append(...inside) }
            } else rest = splitWords(one, limit, isFirst)
            if (rest === one) {
                // A heading goes with what it is the heading of.
                while (at > 1 && said.get(all[at - 1])?.staysWithNext) at -= 1
                if (said.get(all[0])?.staysWithNext && at === 1 && !isForced) at = 0
                rest = null
                at -= 1
            }
            if (rest) tall.set(rest, whole - areaOf(one).height)
            const past = [...(rest ? [rest] : []), ...all.slice(at + 1)]
            for (const one of past) one.remove()
            return past
        }

        // MARK: Where pages end

        /// Whether anything in `one` shows before `mark`.
        const isStart = (one, mark) => {
            const range = document.createRange()
            range.setStart(one, 0)
            range.setEndBefore(mark)
            const before = range.cloneContents(), label = said.get(one)?.label
            if (before.querySelector("img, br, svg, .tn-inline, .tn-anchor, .tn-tab")) return false
            return before.textContent.replace(/[\u200b\s]/g, "") === (label?.textContent.replace(/[\u200b\s]/g, "") ?? "")
        }
        const shows = (one) => one.querySelector("img, svg, .tn-inline, .tn-anchor") !== null || one.textContent.trim() !== ""
        const isEmptyAfter = (one, mark) => {
            const range = document.createRange()
            range.setStartAfter(mark)
            range.setEndAfter(one.lastChild)
            const after = range.cloneContents()
            return !after.querySelector("img, br, svg, .tn-inline, .tn-anchor") && !after.textContent.trim()
        }
        const flow = []
        {
            const from = parts.length ? parts[0][1] : null, headless = []
            for (let one = long.firstElementChild; one && one !== from; one = one.nextElementSibling) headless.push(one)
            // The first words of a page say that it begins with them, so lines
            // with nothing on them before those are of the same page.
            let start = null, isBare = true
            const begins = (kind) => {
                if (kind === "word" && isBare) return
                start = start === "asked" ? start : kind
                isBare = true
            }
            const place = (one, start) => { flow.push({ one, start }); if (shows(one)) isBare = false }
            for (let one of headless) {
                const facts = said.get(one) ?? {}
                if (facts.startsPage) begins("asked")
                for (let mark; mark = [...one.querySelectorAll(".tn-mark")].find((mark) => "blk".includes(mark.kind));) {
                    const kind = { b: "asked", l: "word", k: "column" }[mark.kind], table = mark.closest("table")
                    if (table) {
                        const row = table === one ? [...table.rows].findIndex((row) => row.contains(mark)) : null, paragraph = mark.closest("p, div")
                        let before = paragraph
                        while (before.previousElementSibling && !shows(before.previousElementSibling)) before = before.previousElementSibling
                        const isRowStart = row !== null && kind !== "column" && !before.previousElementSibling && isStart(paragraph, mark)
                        mark.remove()
                        if (isRowStart && row === 0) begins(kind)
                        else if (isRowStart && !table.rows[row].dataset.starts) table.rows[row].dataset.starts = kind
                        else if (!isRowStart && row !== null && kind === "word") table.rows[row].dataset.over = 1
                        continue
                    }
                    if (isStart(one, mark)) {
                        const isAlone = mark.kind !== "l" && isEmptyAfter(one, mark)
                        mark.remove()
                        if (!isAlone) { begins(kind); continue }
                        // A break and nothing else takes no room of its own.
                        if (one.querySelector(".tn-anchor") === null) one.style.cssText += "; height: 0; padding: 0; overflow: hidden"
                        place(one, start)
                        one = start = null
                        begins(kind)
                        break
                    }
                    if (mark.kind !== "l" && isEmptyAfter(one, mark)) {
                        mark.remove()
                        place(one, start)
                        one = start = null
                        begins(kind)
                        break
                    }
                    const rest = divide(one, mark, 0)
                    if (mark.kind === "b") one.style.textAlignLast = ""
                    rest.querySelector(".tn-mark")?.remove()
                    place(one, start)
                    ;[one, start] = [rest, kind]
                }
                if (!one) { if (facts.ends !== undefined) flow.at(-1).ends = facts.ends; continue }
                // Before each row that begins one of Word's pages.
                if (one.tagName === "TABLE") {
                    const table = said.get(one) ?? { heads: 0, whole: [] }
                    for (let row; row = [...one.rows].findIndex((row, index) => index > 0 && row.dataset.starts), row > 0;) {
                        const more = one.cloneNode(false), body = document.createElement("tbody"), rows = [...one.rows].slice(row), kind = rows[0].dataset.starts
                        delete rows[0].dataset.starts
                        if ([...one.rows].slice(0, row).some((above, index) => [...above.cells].some((cell) => index + cell.rowSpan > row))) continue
                        for (const part of one.querySelectorAll(":scope > colgroup")) more.append(part.cloneNode(true))
                        const heads = row > table.heads ? table.heads : 0
                        for (const head of [...one.rows].slice(0, heads)) body.append(head.cloneNode(true))
                        body.append(...rows)
                        more.append(body)
                        said.set(more, { ...table, heads, gone: (table.gone ?? 0) + row - heads })
                        place(one, start)
                        ;[one, start] = [more, kind]
                    }
                }
                place(one, start)
                flow.at(-1).ends = said.get(one)?.ends ?? facts.ends
                start = null
                if (facts.ends !== undefined) isBare = true
            }
        }
        for (const [index, [number, mark]] of parts.entries()) {
            const inside = [], holder = make("div", "tn-words")
            for (let one = mark.nextElementSibling; one && one !== parts[index + 1]?.[1]; one = one.nextElementSibling) inside.push(one)
            holder.append(...inside)
            parts[index] = [number, holder]
        }
        const partOf = new Map(parts)

        // MARK: Pages

        const pages = [], bench = make("div", "")
        bench.style.cssText = "position: absolute; left: 0; top: 0; visibility: hidden"
        document.body.append(bench)
        const sections = told.sections.map((section) => ({ ...section, blocks: [] }))
        {
            let at = 0
            for (const one of flow) {
                sections[Math.min(at, sections.length - 1)].blocks.push(one)
                if (one.ends !== undefined) at = one.ends + 1
            }
        }
        long.remove()

        const named = (number, way) => {
            const letters = () => String.fromCharCode(97 + (number - 1) % 26).repeat(Math.ceil(number / 26))
            const roman = () => { let left = number, all = ""; for (const [value, sign] of [[1000, "m"], [900, "cm"], [500, "d"], [400, "cd"], [100, "c"], [90, "xc"], [50, "l"], [40, "xl"], [10, "x"], [9, "ix"], [5, "v"], [4, "iv"], [1, "i"]]) while (left >= value) { all += sign; left -= value } return all }
            if (number < 1) return String(number)
            return { lowerRoman: roman, upperRoman: () => roman().toUpperCase(), lowerLetter: letters, upperLetter: () => letters().toUpperCase(), numberInDash: () => `- ${number} -` }[way]?.() ?? String(number)
        }
        const running = new Map()
        /// A header or a footer as wide as the section's text, and how high.
        const run = (number, section) => {
            const width = section.width - section.left - section.right, key = `${number} ${width}`
            if (number === undefined || !partOf.has(number)) return null
            if (!running.has(key)) {
                const holder = partOf.get(number).cloneNode(true), from = [...partOf.get(number).querySelectorAll("*")], to = [...holder.querySelectorAll("*")]
                for (const [index, part] of from.entries()) if (said.has(part)) {
                    const facts = { ...said.get(part) }
                    if (facts.label) facts.label = to[from.indexOf(facts.label)]
                    said.set(to[index], facts)
                }
                holder.style.width = mm(width)
                bench.append(holder)
                settle(holder, section, { left: section.left, width })
                running.set(key, { holder, height: holder.offsetHeight })
            }
            return running.get(key)
        }
        let page = null, count = 0
        const turn = (section, isNew) => {
            if (section.side && isNew && (count + 1) % 2 !== section.side % 2) count += 1
            count = isNew && section.start !== undefined && section.start !== null ? section.start : count + 1
            const which = isNew && section.hasFirst ? "first" : told.hasEvenPages && count % 2 === 0 ? "even" : "default"
            const sheet = make("div", "tn-page"), head = run(section.heads[which], section), foot = run(section.feet[which], section)
            Object.assign(sheet.style, { width: mm(section.width), height: mm(section.height) })
            document.body.append(sheet)
            const top = Math.max(section.top, head ? section.header + head.height : 0), bottom = section.height - Math.max(section.bottom, foot ? section.footer + foot.height : 0)
            for (const [part, place] of [[head, section.header], [foot, foot && section.height - section.footer - foot.height]]) {
                if (!part) continue
                const own = part.holder.cloneNode(true)
                Object.assign(own.style, { left: mm(section.left), top: mm(place) })
                sheet.append(own)
            }
            page = { sheet, section, top, bottom: Math.max(bottom, top + 36), at: top, number: named(count, section.numbers), notes: [] }
            pages.push(page)
        }
        /// Room on this page for what goes on in it, from where the last ended.
        const begin = (section, column) => {
            const holder = make("div", "tn-words")
            Object.assign(holder.style, { left: mm(column.left), top: mm(page.at), width: mm(column.width / share), transform: `scale(${share})` })
            page.sheet.append(holder)
            return holder
        }
        const heightOf = (holder) => {
            const last = holder.lastElementChild, from = areaOf(holder).top
            if (!last) return 0
            const space = last.tagName === "TABLE" ? 0 : parseFloat(getComputedStyle(last).paddingBottom) * (areaOf(last).width / last.offsetWidth || 1) || 0
            return Math.max(...[...holder.children].slice(-3).map((one) => areaOf(one).bottom)) - from - space
        }
        /// How far down words may go, with room left under them for the notes
        /// that those above it have.
        const least = (holder, limit) => {
            const from = areaOf(page.sheet).top, notes = [...holder.querySelectorAll(".tn-note")].map((mark) => [areaOf(mark.parentElement).bottom - from, noteHeight(mark.dataset.part)])
            const taken = page.notes.reduce((sum, mark) => sum + noteHeight(mark.dataset.part), page.notes.length ? 7 : 0)
            let room = limit - taken, sum = page.notes.length ? 0 : 7
            for (const [bottom, height] of notes) {
                if (bottom > room) break
                sum += height
                // The line it is on stays, if there is room for both.
                room = Math.max(Math.min(room, limit - taken - sum), Math.min(bottom, limit - taken - height))
            }
            return room
        }
        const noteHeights = new Map(), noteHeight = (part) => {
            if (!noteHeights.has(part)) noteHeights.set(part, run(Number(part), page.section)?.height ?? 0)
            return noteHeights.get(part)
        }
        const keepNotes = (holder) => { page.notes.push(...holder.querySelectorAll(".tn-note")) }

        /// Moves `queue` into columns and pages, each split where it is full.
        const pour = (queue, section, columns, scale) => {
            // Columns that end above something else are as long as one another.
            const isEven = columns.length > 1 && sections[sections.indexOf(section) + 1]?.isContinuous
            let index = 0, bottom = page.bottom
            while (queue.length) {
                const column = columns[index], holder = begin(section, column), from = areaOf(page.sheet).top
                if (index === 0) {
                    const each = queue.reduce((sum, { height }) => sum + height, 0) / columns.length + 14
                    bottom = isEven ? Math.min(page.bottom, page.at + each) : page.bottom
                } else if (index === columns.length - 1) bottom = page.bottom
                if (scale !== 1) Object.assign(holder.style, { width: mm(column.width / share / scale), transform: `scale(${share * scale})` })
                let added = 0
                for (;;) {
                    while (queue.length && page.at + added <= bottom && !(added && queue[0].start === "column" && columns.length > 1)) {
                        const next = queue.shift()
                        holder.append(next.one)
                        added += next.height * scale
                    }
                    added = heightOf(holder)
                    if (!queue.length || page.at + added > bottom || queue[0].start === "column" && columns.length > 1) break
                }
                const isTop = page.at <= page.top + 0.5
                clearPage(holder, section, column)
                const rest = cut(holder, from + least(holder, bottom), isTop)
                queue.unshift(...rest.map((one) => ({ one, height: tall.get(one) ?? 0 })))
                keepNotes(holder)
                const isBreak = queue[0]?.start === "column" && !rest.length
                if (isBreak) queue[0].start = null
                if (!queue.length) {
                    page.at = Math.max(page.end ?? 0, page.at + heightOf(holder) + after(holder))
                    return
                }
                if (!holder.children.length) holder.remove()
                index += 1
                if (index < columns.length) { page.end = Math.max(page.end ?? 0, page.at + heightOf(holder)); continue }
                index = 0
                turn(section, false)
            }
        }
        const after = (holder) => { const last = holder.lastElementChild; return last && last.tagName !== "TABLE" ? parseFloat(getComputedStyle(last).paddingBottom) || 0 : 0 }
        /// The same for what lies on the page and not by its paragraph.
        const clearPage = (holder, section, column) => {
            for (const mark of holder.querySelectorAll(".tn-anchor")) {
                const facts = told.objects[mark.dataset.object]
                if (!facts.wrap || ["paragraph", "line"].includes(facts.down) || mark.isClear) continue
                mark.isClear = true
                const from = areaOf(page.sheet).top, y = down(facts, section, 0) - (areaOf(holder).top - from), x = across(facts, section, column), width = column.width
                if (x >= width || x + facts.width <= 0 || y + facts.height <= 0) continue
                const isLeft = x + facts.width / 2 < width / 2, taken = isLeft ? x + facts.width + facts.gap[1] : width - x + facts.gap[3], isPast = facts.wrap === "past" || width - taken < 72
                const room = make("i", "tn-room")
                Object.assign(room.style, { display: "block", float: isPast || isLeft ? "left" : "right", width: mm(isPast ? width : taken), height: mm(y + facts.height + facts.gap[2]), shapeOutside: `inset(${Math.max(0, y - facts.gap[0])}px 0 0 0)` })
                holder.prepend(room)
            }
        }
        const down = (facts, section, paragraph) => {
            const ways = { page: [0, section.height], topMargin: [0, section.top], insideMargin: [0, section.top], margin: [section.top, section.height - section.top - section.bottom], bottomMargin: [section.height - section.bottom, section.bottom], outsideMargin: [section.height - section.bottom, section.bottom] }
            const [from, room] = ways[facts.down] ?? [paragraph, 0], share = { top: 0, inside: 0, center: 0.5, bottom: 1, outside: 1 }[facts.alignY]
            return share === undefined ? from + facts.y : from + (room - facts.height) * share
        }

        /// The pages Word made that nothing in the file says the start of.
        let missing = told.pageCount && hasWord ? told.pageCount : 0
        const chunks = []
        for (const section of sections) {
            const width = section.width - section.left - section.right
            let left = section.left
            section.places = section.columns.length ? section.columns.map(([width, space]) => { const place = { left, width }; left += width + space; return place }) : [{ left, width }]
            // Measured where it is as wide as it will be.
            const holder = make("div", "tn-words")
            holder.style.width = mm(section.places[0].width / share)
            holder.append(...section.blocks.map(({ one }) => one))
            bench.append(holder)
            settle(holder, section, section.places[0])
            section.chunks = []
            for (const block of section.blocks) {
                block.height = areaOf(block.one).height * share
                tall.set(block.one, block.height)
                if (!section.chunks.length || block.start === "asked" || block.start === "word" && section.places.length === 1) section.chunks.push({ blocks: [], pages: 1, start: block.start, section })
                const chunk = section.chunks.at(-1)
                chunk.blocks.push(block)
                if (block.one.tagName === "TABLE") chunk.pages += [...block.one.rows].filter((row) => row.dataset.over).length
            }
            // Out of the page, where taking each from it would lay out the rest.
            holder.remove()
            for (const chunk of section.chunks) {
                const room = section.height - section.top - section.bottom
                chunk.share = chunk.blocks.reduce((sum, block) => sum + block.height, 0) / room
                chunks.push(chunk)
            }
        }
        if (missing) {
            missing -= chunks.reduce((sum, chunk) => sum + chunk.pages, 0) - sections.slice(1).filter((section) => section.isContinuous).length
            while (missing-- > 0) {
                const most = chunks.reduce((most, chunk) => chunk.share - chunk.pages > most.share - most.pages ? chunk : most)
                if (most.share <= most.pages + 0.02) break
                most.pages += 1
            }
        }
        const isKnown = hasWord || chunks.length === told.pageCount
        for (const section of sections) {
            const isNew = !page || !section.isContinuous
            if (isNew) turn(section, true); else page.section = section
            page.end = 0
            for (const [index, chunk] of section.chunks.entries()) {
                if (index) turn(section, false)
                const { blocks } = chunk
                const queue = blocks.map((block, index) => ({ ...block, start: index ? block.start : null }))
                let scale = 1
                const room = page.bottom - page.at, sum = blocks.reduce((sum, block) => sum + block.height, 0) / room / chunk.pages
                if (isKnown && section.places.length === 1 && sum > 0.8 && sum < (hasWord ? 1.6 : 1.15)) scale = fit(queue, section, room, chunk.pages)
                pour(queue, section, section.places, scale)
            }
        }
        /// How much smaller `queue` has to be to go on so many pages, or 1 when
        /// it would be too small to be what Word had there.
        function fit(queue, section, room, count) {
            const holder = begin(section, section.places[0]), width = section.places[0].width
            holder.append(...queue.map(({ one }) => one))
            const isIn = (scale) => {
                Object.assign(holder.style, { width: mm(width / share / scale), transform: `scale(${share * scale})` })
                const all = heightOf(holder)
                return count === 1 ? page.at + all <= least(holder, page.bottom) + 0.5 : all <= room * count * 0.97
            }
            let scale = 1
            if (!isIn(1)) {
                let low = \#(leastScale), up = 1
                if (isIn(low)) { for (let turn = 0; turn < 6; turn++) { const middle = (low + up) / 2; if (isIn(middle)) low = middle; else up = middle } scale = low }
            }
            holder.remove()
            return scale
        }
        // MARK: What is put on a page once it is known

        for (const page of pages) {
            const { sheet, section, number, notes } = page
            if (notes.length) {
                const holder = make("div", "tn-words"), rule = make("div", "tn-rule")
                holder.append(rule)
                for (const mark of notes) { const note = run(Number(mark.dataset.part), section); if (note) holder.append(...note.holder.childNodes) }
                Object.assign(holder.style, { left: mm(section.left), width: mm(section.width - section.left - section.right) })
                sheet.append(holder)
                holder.style.top = mm(page.bottom - holder.offsetHeight)
            }
            for (const mark of sheet.querySelectorAll(".tn-number")) mark.textContent = number
            for (const mark of sheet.querySelectorAll(".tn-count")) mark.textContent = pages.length
        }
        const used = new Set()
        for (const { sheet, section } of pages) {
            const from = areaOf(sheet)
            for (const mark of [...sheet.querySelectorAll(".tn-anchor")]) {
                const number = Number(mark.dataset.object), facts = told.objects[number], one = mark.closest("p, div"), room = roomOf(one), kept = objects.get(number)
                if (!kept) continue
                const box = used.has(number) ? kept.cloneNode(true) : kept
                used.add(number)
                const cell = mark.closest("td"), holder = mark.closest(".tn-words"), left = (cell ? areaOf(cell).left + parseFloat(cell.style.paddingLeft || 0) : areaOf(holder).left) - from.left
                const x = across(facts, section, { left, width: cell ? cell.clientWidth : holder.offsetWidth }) + left
                let y = down(facts, section, room.top - from.top)
                // Word keeps what lies by a paragraph on the page it is on.
                if (["paragraph", "line"].includes(facts.down)) y = Math.max(0, Math.min(y, section.height - facts.height))
                Object.assign(box.style, { position: "absolute", left: mm(x), top: mm(y), zIndex: facts.isBehind ? -1 : 1 })
                box.dataset.order = facts.order
                box.classList.add("tn-words")
                if (facts.isBehind) sheet.prepend(box); else sheet.append(box)
            }
            const boxes = [...sheet.querySelectorAll(":scope > .tn-object")]
            const order = (a, b) => a.dataset.order - b.dataset.order
            sheet.prepend(...boxes.filter((box) => box.style.zIndex === "-1").sort(order))
            sheet.append(...boxes.filter((box) => box.style.zIndex !== "-1").sort(order))
            for (const box of boxes) box.style.zIndex = ""
        }
        const places = new Map()
        for (const [at, { sheet }] of pages.entries()) for (const mark of sheet.querySelectorAll("a[name]")) if (!places.has(mark.name)) places.set(mark.name, at)
        for (const link of document.querySelectorAll("a[href]")) {
            const address = link.getAttribute("href").trim()
            if (!address.startsWith("#")) { link.setAttribute("href", address); continue }
            let name = address.slice(1)
            try { name = decodeURIComponent(name) } catch {}
            const at = places.get(name)
            if (at === undefined) link.removeAttribute("href"); else link.setAttribute("href", `\#(WordDocument.linkScheme):${at}`)
        }
        bench.remove()
        probe.remove()
        const sheets = pages.map(({ sheet }) => sheet)
        """# + "\n" + SlidePage.areas

    /// The smallest a page is drawn, for as much to be on it as Word had: less
    /// than this and what the file says of its pages is about another one.
    static let leastScale = 0.75

    @MainActor
    static func arguments(for document: WordDocument, missing: [String]) throws -> [String: Any] {
        [
            "facts": String(decoding: try JSONEncoder().encode(document.facts), as: UTF8.self), "formulas": document.formulas.map(outline),
            "fonts": StandInFonts.rules(for: missing), "lines": StandInFonts.lines(for: missing),
        ]
    }

    /// A formula as the script draws it, set as the app sets one: its outline,
    /// with its lengths as shares of the size of its letters, and its words.
    /// One that can't be set is its words alone.
    private static func outline(_ formula: WordDocument.Formula) -> [String: Any] {
        guard let markup = try? MathMarkup(formula.latex), let set = MathSetting(markup, isInline: formula.isInline) else { return ["words": formula.words] }
        var path = ""
        func add(_ letter: String, _ points: UnsafeMutablePointer<CGPoint>, _ count: Int) {
            path += letter
            for index in 0..<count { path += String(format: "%.4f %.4f ", points[index].x, points[index].y) }
        }
        set.outline.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: add("M", points, 1)
            case .addLineToPoint: add("L", points, 1)
            case .addQuadCurveToPoint: add("Q", points, 2)
            case .addCurveToPoint: add("C", points, 3)
            case .closeSubpath: path += "Z"
            @unknown default: break
            }
        }
        return ["path": path, "width": set.size.width, "height": set.size.height, "baseline": set.baseline, "words": markup.words]
    }
}
