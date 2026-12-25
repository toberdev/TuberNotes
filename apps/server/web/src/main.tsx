import { createRoot, hydrateRoot } from 'react-dom/client'

import './app.css'
import { App, makeRouter } from './app.tsx'
import './site.css'

const root = document.getElementById('root')!
const router = makeRouter()

const isBuilt = !!root.firstElementChild
// As the router's own server rendering says it: without this it draws the page
// a little differently from how prerender.tsx drew it.
if (isBuilt) router.ssr = { manifest: undefined }

// A page built ahead stays on the screen until its script is ready to take over.
await router.load()
if (isBuilt) hydrateRoot(root, <App router={router} />)
else createRoot(root).render(<App router={router} />)
