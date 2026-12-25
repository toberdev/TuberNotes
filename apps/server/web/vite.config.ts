import tailwindcss from '@tailwindcss/vite'
import { tanstackRouter } from '@tanstack/router-plugin/vite'
import react from '@vitejs/plugin-react-swc'
import { defineConfig } from 'vite'

export default defineConfig({
    plugins: [
        tanstackRouter({ target: 'react', autoCodeSplitting: true }),
        react(),
        tailwindcss(),
    ],
    resolve: { alias: { '@': '/src' } },
    build: {
        // The server hands out what is under /static, and nothing else.
        assetsDir: 'static/built',
        // One stylesheet, so a page built ahead is dressed before any script runs.
        cssCodeSplit: false,
        // What the content security policy refuses.
        assetsInlineLimit: 0,
    },
    server: { proxy: { '/api': 'http://localhost:5150' } },
})
