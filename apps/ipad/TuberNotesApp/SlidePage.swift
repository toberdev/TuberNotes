import Foundation
import TNFormat

/// The scripts of ours that see to the page the system makes of a slide
/// (`OfficePrinter`) before it is kept. The deck's own never run.
enum SlidePage {
    /// The fonts the page asks for and has not got, by name. The page is asked
    /// and not this app, whose own fonts, the ones a person added to it, are
    /// no other process's: a font is missing when naming it changes nothing,
    /// whatever comes after it.
    static let missingFonts = """
        const asked = new Set()
        for (const sheet of document.styleSheets) for (const rule of sheet.cssRules)
            if (rule.style?.fontFamily) asked.add(rule.style.fontFamily.replace(/^["']|["']$/g, ""))
        const pen = document.createElement("canvas").getContext("2d")
        const width = (fonts) => { pen.font = `40px ${fonts}`; return pen.measureText("Mild waffles, 0123").width }
        return [...asked].filter((name) => /^[^,"\\\\{}<>\\n]+$/.test(name) && ["monospace", "serif"].every((other) => width(`"${name}", ${other}`) === width(other)))
        """

    /// Puts the page right by the marks in its words (`SlideMarkup.marked`),
    /// and takes them out; sets the slides one under another with nothing
    /// between them; and hides the "Loading…" the system leaves where it was
    /// slow, whose word a search would find.
    static let layOut = """
        const style = document.createElement("style")
        style.textContent = fonts + "body, div.slide { margin: 0 !important } div.loading-slide { display: none !important }"
        document.head.append(style)
        const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), found = []
        while (walk.nextNode()) {
            const words = walk.currentNode, whole = words.data
            if (!whole.includes("\(SlideMarkup.open)")) continue
            for (const [, kind, first, second] of whole.matchAll(/\(SlideMarkup.open)([bfhrp])(-?\\d+),(\\d+)\(SlideMarkup.close)/g))
                found.push({ kind, first: Number(first), second: Number(second), run: words.parentElement })
            words.data = whole.replace(/\(SlideMarkup.open)[^\(SlideMarkup.close)]*\(SlideMarkup.close)/g, "")
        }
        const box = (run) => run.closest("div[style*='position:absolute']")
        const resize = (part, share, closer) => {
            const inside = [...part.querySelectorAll("p, p *")].map((words) => [words, getComputedStyle(words)])
                .map(([words, now]) => [words, parseFloat(now.fontSize), parseFloat(now.lineHeight)])
            for (const [words, size, line] of inside) {
                words.style.fontSize = size * share + "px"
                if (words.tagName === "P" && (line || closer)) words.style.lineHeight = line ? line * share * (1 - closer) + "px" : 1.2 - closer
            }
        }
        for (const { first, second, run } of found.filter((mark) => mark.kind === "f")) if (box(run)) resize(box(run), first / 1e5, second / 1e5)
        // A thing nearer to lying on its side than to standing is given its
        // place as it then stands, its width and height the other way round,
        // and words on their side in a box want theirs the other way again.
        const turn = (part, degrees, onSide, more) => {
            const lying = ((degrees % 180) + 180) % 180
            if ((lying >= 45 && lying < 135) !== onSide) {
                const { offsetLeft: left, offsetTop: top, offsetWidth: width, offsetHeight: height } = part
                Object.assign(part.style, { left: left + (width - height) / 2 + "px", top: top + (height - width) / 2 + "px", width: height + "px", height: width + "px" })
            }
            part.style.transform = `rotate(${degrees}deg) ${more}`
        }
        for (const { first, second, run } of found.filter((mark) => mark.kind === "r"))
            if (box(run)) turn(box(run), first / 6e4, second > 0, `rotate(${second / 6e4}deg)`)
        // A bullet bigger than its words doesn't push their lines apart.
        for (const bullet of document.querySelectorAll("p > span:first-child")) if (parseFloat(getComputedStyle(bullet).marginLeft) < 0) bullet.style.lineHeight = 0
        // Words that come out taller than their box, in a font that isn't quite
        // the deck's, would run over what is under them or off the slide.
        for (const { first, run } of found.filter((mark) => mark.kind === "h")) {
            const part = box(run), inside = part?.firstElementChild, isTall = () => inside.offsetHeight > part.offsetHeight * 1.02 + 1
            if (!inside) continue
            if (first && isTall()) {
                part.style.whiteSpace = "nowrap"
                if (part.scrollWidth > part.offsetWidth * 1.1) part.style.whiteSpace = ""
            }
            for (let turn = 0; turn < 8 && isTall(); turn++) resize(part, 0.97, 0)
        }
        for (const { first, run } of found.filter((mark) => mark.kind === "b")) {
            const size = parseFloat(getComputedStyle(run).fontSize)
            Object.assign(run.style, { fontSize: size * 2 / 3 + "px", position: "relative", top: -size * first / 1e5 + "px", lineHeight: 0 })
        }
        for (const { first, second, run } of found.filter((mark) => mark.kind === "p")) {
            const picture = box(run)?.nextElementSibling, cut = picture?.querySelector(":scope > img")
            box(run)?.remove()
            if (picture?.tagName !== "IMG" && !cut) continue
            // What shows of a cropped one is a share of its frame.
            if (cut) for (const [side, whole] of [["left", "offsetWidth"], ["top", "offsetHeight"], ["width", "offsetWidth"], ["height", "offsetHeight"]])
                cut.style[side] = 100 * parseFloat(getComputedStyle(cut)[side]) / picture[whole] + "%"
            turn(picture, first / 6e4, false, `scale(${second & 1 ? -1 : 1}, ${second & 2 ? -1 : 1})`)
        }
        const sheets = [...document.querySelectorAll("div.slide")]
        """ + "\n" + areas

    /// Waits for what the page can be done without, and gives back where each of
    /// `sheets` is and how many different pictures are on it, not counting what
    /// is drawn in lines.
    static let areas = """
        const pictures = [...document.images].map((picture) => [picture, picture])
        for (const part of document.querySelectorAll("[style*='background-image']"))
            for (const [, address] of part.style.backgroundImage.matchAll(/url\\("?([^")]+)"?\\)/g)) pictures.push([part, Object.assign(new Image(), { src: address })])
        await Promise.all(pictures.map(([, picture]) => picture.decode().catch(() => {})))
        await document.fonts.ready
        return sheets.map((slide) => {
            const place = slide.getBoundingClientRect(), shown = new Set()
            for (const [part, picture] of pictures) {
                const own = part.getBoundingClientRect(), isDrawing = /\\.(pdf|svg)$/.test(picture.src)
                const isOn = own.right > place.left && own.left < place.right && own.bottom > place.top && own.top < place.bottom
                if (slide.contains(part) && isOn && own.width && own.height && picture.naturalWidth && !isDrawing) shown.add(picture.src)
            }
            return [place.x + scrollX, place.y + scrollY, place.width, place.height, shown.size]
        })
        """
}
