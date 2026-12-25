import { createMemoryHistory } from '@tanstack/react-router'
import { renderToString } from 'react-dom/server'

import { App, makeRouter } from './app.tsx'

/** A page as it is before any script runs, and what goes in its head. */
export const draw = async (path: string) => {
    const router = makeRouter(createMemoryHistory({ initialEntries: [path] }))
    await router.load()
    const html = renderToString(<App router={router} />)
    // React writes the title and the like first, for whoever has a head to put them in.
    const head = /^(?:<title>.*?<\/title>|<meta[^>]*>|<link[^>]*>)*/.exec(
        html
    )![0]

    return { head, page: html.slice(head.length) }
}
