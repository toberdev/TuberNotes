// The pages anybody may read, written out whole. The rest share app.html, which
// is empty until the script fills it. The server's src/controllers/pages.rs
// says which address gets which.
import { readFile, rm, writeFile } from 'node:fs/promises'

import { draw } from './dist-prerender/prerender.js'

const shell = await readFile('dist/index.html', 'utf8')
const write = (name, { head, page }) =>
    writeFile(
        `dist/${name}.html`,
        // Functions, because a $ in a plain replacement means something.
        shell
            .replace('<!--head-->', () => head)
            .replace('<!--page-->', () => page)
    )

await write('app', { head: '<title>TuberNotes</title>', page: '' })
for (const [name, path] of [
    ['index', '/'],
    ['move-from-goodnotes', '/move-from-goodnotes'],
    ['privacy', '/privacy'],
    ['404', '/404'],
]) {
    await write(name, await draw(path))
}
await rm('dist-prerender', { recursive: true })
